"""Compile host decisions into a bounded sequence. No inference or network."""
import json
import math
import shutil
import subprocess
import tempfile
from pathlib import Path


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def write(path, data):
    with path.open("x", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2)


def require(valid, error):
    if not valid:
        raise ValueError(error)


def fields(obj, keys):
    require(isinstance(obj, dict) and obj.keys() <= set(keys.split()), f"未知字段或格式不正确，允许 {keys}")


def number(v):
    return type(v) in (int, float) and math.isfinite(v)


def point(p):
    require(isinstance(p, list) and len(p) == 2 and all(number(v) and 0 <= v < 1 for v in p),
            "坐标应是 [x, y]，每项在 [0, 1) 内")


def string(s, limit):
    require(isinstance(s, str) and s.strip() and len(s) <= limit and not any(ord(c) < 32 for c in s),
            f"请提供非空单行文字，长度不超过 {limit}")


def asset(base, name, suffixes):
    string(name, 4096)
    path = (base / name).resolve(strict=True)
    require(path.is_file() and path.suffix.lower() in suffixes, f"不支持的素材 {name}")
    return str(path)


def tool(name):
    for candidate in (shutil.which(name), f"/opt/homebrew/bin/{name}", f"/usr/local/bin/{name}"):
        if candidate and Path(candidate).is_file():
            return candidate
    raise ValueError(f"缺少 {name}，请安装 FFmpeg")


def probe(path):
    data = subprocess.check_output([tool("ffprobe"), "-v", "error", "-protocol_whitelist", "file",
                                    "-show_entries", "format=duration:stream=codec_type",
                                    "-of", "json", str(path)])
    meta = json.loads(data)
    return float(meta["format"]["duration"]), [s["codec_type"] for s in meta["streams"]]


AUDIO = {".wav", ".m4a", ".mp3", ".aiff", ".aif", ".flac"}


def compile_chain(path):
    chain = read(path)
    fields(chain, "version title pages steps")
    require(type(chain["version"]) is int and chain["version"] == 1, "需要 version 1")
    string(chain["title"], 40)
    pages = chain["pages"]
    require(isinstance(pages, dict) and pages, "缺少页面")
    for name, page in pages.items():
        string(name, 60)
        kind = page["kind"]
        if kind == "image":
            fields(page, "kind image")
            page["image"] = asset(path.parent, page["image"], {".png", ".jpeg", ".jpg"})
        elif kind == "desktop":
            fields(page, "kind")
        else:
            require(kind == "board", f"未知页面类型 {kind}")
            fields(page, "kind title nodes edges")
            string(page["title"], 36)
            nodes = page["nodes"]
            require(isinstance(nodes, list) and 1 <= len(nodes) <= 12, "画板需要 1 到 12 个节点")
            for node in nodes:
                fields(node, "at label detail")
                point(node["at"])
                string(node["label"], 12)
                if "detail" in node:
                    string(node["detail"], 22)
            for pair in page.get("edges", []):
                require(isinstance(pair, list) and len(pair) == 2 and pair[0] != pair[1] and
                        all(type(i) is int and 0 <= i < len(nodes) for i in pair), "连线需要两个不同节点的下标")
    steps = chain["steps"]
    require(isinstance(steps, list) and 1 <= len(steps) <= 500, "需要 1 到 500 步")
    for n, step in enumerate(steps, 1):
        try:
            fields(step, "page seconds say audio point label note marks click app")
            page = pages[step["page"]]
            string(step["say"], 54)
            if "point" in step:
                point(step["point"])
            if "label" in step:
                require("point" in step, "指针说明需要 point")
                string(step["label"], 16)
            if "note" in step:
                string(step["note"], 26)
            marks = step.get("marks", [])
            require(isinstance(marks, list) and len(marks) <= 20, "标记格式错误或数量过多")
            for mark in marks:
                fields(mark, "kind points")
                points = mark["points"]
                require(mark["kind"] in ("pen", "ring", "arrow") and isinstance(points, list)
                        and 2 <= len(points) <= (2 if mark["kind"] == "ring" else 256), "标记类型或点数错误")
                for p in points:
                    point(p)
            if "app" in step:
                string(step["app"], 180)
                require(page["kind"] == "desktop", "只有桌面步骤可以切换应用")
            if "click" in step:
                require(page["kind"] == "desktop" and "point" in step, "真实点击只允许在桌面指向明确目标")
                ref = (path.parent / step["click"]).resolve(strict=True)
                require(read(ref / "frame.json")["bundle"] and (ref / "page.png").is_file(), "缺少探索记录")
                if "app" in step:
                    require(read(ref / "frame.json")["bundle"] == step["app"], "应用与点击记录不一致")
                step["click"] = str(ref)
            seconds = step.get("seconds", 0)
            require(number(seconds) and (seconds >= 1.4 or ("seconds" not in step and "audio" in step)),
                    "每步至少 1.4 秒")
            if "audio" in step:
                step["audio"] = asset(path.parent, step["audio"], AUDIO)
                length, tracks = probe(step["audio"])
                require(tracks == ["audio"] and length > 0, "需要单独的旁白音轨")
                seconds = max(seconds, 1.4, length + 0.25)
            require(seconds <= 180, "单步不能超过 180 秒")
            step["seconds"] = seconds
        except (ValueError, OSError, KeyError, TypeError) as e:
            raise ValueError(f"第 {n} 步，{e}") from e
    return chain


def stamp(seconds):
    minutes, ms = divmod(round(seconds * 1000), 60000)
    hours, minutes = divmod(minutes, 60)
    return f"{hours:02}:{minutes:02}:{ms // 1000:02},{ms % 1000:03}"


def subtitles(steps, times):
    return "".join(f"{n+1}\n{stamp(times[n])} --> {stamp(times[n+1])}\n{s['say']}\n\n"
                   for n, s in enumerate(steps))


def merge(folder):
    steps = read(folder / "chain.json")["steps"]
    times = read(folder / "timing.json")
    require(len(times) == len(steps) + 1 and all(number(t) and t >= 0 for t in times)
            and all(a < b for a, b in zip(times, times[1:])), "录制时间线不完整")
    capture = folder / "capture.mp4"
    duration, tracks = probe(capture)
    require(tracks == ["video"] and abs(duration - times[-1]) < 0.5, "录屏与时间线不一致")
    voiced = any("audio" in s for s in steps)
    ff = [tool("ffmpeg"), "-nostdin", "-v", "error", "-n"]
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        tmp = Path(tmp)
        cmd = ff + ["-i", capture]
        if voiced:
            # One seekable PCM timeline avoids a separate ffmpeg input per sentence.
            fmt = ["-f", "s16le", "-ar", "48000", "-ac", "1"]
            with (tmp / "voice.pcm").open("wb") as f:
                f.truncate(round(duration * 48000) * 2)
                for n, step in enumerate(steps):
                    if "audio" not in step:
                        continue
                    file = asset(folder, step["audio"], AUDIO)
                    require(Path(file).parent == folder, "旁白必须在录制目录内")
                    data = subprocess.check_output(ff + ["-protocol_whitelist", "file", "-i", file,
                                                         "-t", "181", *fmt, "pipe:1"])
                    first = round(times[n] * 48000) * 2
                    last = round(min(times[n + 1], duration) * 48000) * 2
                    require(0 < len(data) <= last - first, f"第 {n+1} 步音频为空或超时")
                    f.seek(first)
                    f.write(data)
            cmd += [*fmt, "-i", tmp / "voice.pcm", "-c:a", "aac", "-b:a", "160k"]
        (tmp / "captions.srt").write_text(subtitles(steps, times), encoding="utf-8")
        subprocess.run(cmd + ["-c:v", "copy", "-movflags", "+faststart", tmp / "final.mp4"], check=True)
        length, tracks = probe(tmp / "final.mp4")
        require(abs(length - duration) < 0.15 and "video" in tracks and ("audio" in tracks) == voiced,
                "合成文件校验失败")
        for name in ("captions.srt", "final.mp4"):
            (tmp / name).replace(folder / name)
    print(json.dumps({"video": str(folder / "final.mp4"), "seconds": length, "tracks": tracks}, ensure_ascii=False))


def join_takes(destination, folders):
    """Normalize different capture sizes and align audio to the new frame boundaries."""
    require(len(folders) >= 2, "至少需要两个录制目录")
    destination.mkdir(parents=True)
    plan = {"version": 1, "title": "Dex", "pages": {}, "steps": []}
    cmd = [tool("ffmpeg"), "-nostdin", "-v", "error", "-n"]
    filters, times, frame_count = [], [], 0
    for i, folder in enumerate(folders):
        capture = folder / "capture.mp4"
        length, tracks = probe(capture)
        source = read(folder / "chain.json")
        starts = read(folder / "timing.json")
        require(tracks == ["video"] and len(starts) == len(source["steps"]) + 1
                and abs(length - starts[-1]) < 0.5, f"录制目录不完整 {folder}")
        cmd += ["-i", capture]
        count = round(length * 30)
        filters.append(f"[{i}:v]setpts=PTS-STARTPTS,fps=30,scale=1280:720:force_original_aspect_ratio=decrease,"
                       "pad=1280:720:(ow-iw)/2:(oh-ih)/2,setsar=1,format=yuv420p,"
                       f"tpad=stop_mode=clone:stop_duration=1,trim=end_frame={count}[v{i}]")
        for step, start in zip(source["steps"], starts):
            times.append(frame_count / 30 + start)
            page = step["page"]
            step["page"] = f"{i}-{page}"
            plan["pages"][step["page"]] = source["pages"][page]
            if "audio" in step:
                original = Path(asset(folder, step["audio"], AUDIO))
                require(original.parent == folder, "旁白必须在录制目录内")
                name = f"voice-{len(times)}{original.suffix}"
                shutil.copyfile(original, destination / name)
                step["audio"] = name
            plan["steps"].append(step)
        frame_count += count
    times.append(frame_count / 30)
    filters.append("".join(f"[v{i}]" for i in range(len(folders))) + f"concat=n={len(folders)}:v=1:a=0[v]")
    subprocess.run(cmd + ["-filter_complex", ";".join(filters), "-map", "[v]", "-c:v", "libx264",
                          "-preset", "fast", "-crf", "17", destination / "capture.mp4"], check=True)
    write(destination / "chain.json", plan)
    write(destination / "timing.json", times)
    merge(destination)
