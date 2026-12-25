import SwiftUI

private let dayTime: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "MM/dd HH:mm"
    return f
}()
private let eventTime: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss.SSS"
    return f
}()

private func stamp(_ ms: Double, _ format: DateFormatter = dayTime) -> String {
    format.string(from: Date(timeIntervalSince1970: ms / 1000))
}
private func elapsed(_ ms: Double) -> String {
    if ms < 1000 { return "\(Int(ms)) ms" }
    if ms < 60000 { return String(format:"%.2f 秒", ms/1000) }
    return "\(Int(ms)/60000) 分 \(Int(ms/1000)%60) 秒"
}

enum LogActor: String, CaseIterable {
    case ai = "AI", executor = "执行器", user = "用户", system = "系统"
    var color: Color {
        switch self {
        case .ai: return .indigo
        case .executor: return .blue
        case .user: return .teal
        case .system: return .secondary
        }
    }
}

extension TraceEvent {
    // The caller of a job and the party responsible for an event are independent.
    var origin: LogActor {
        switch actor {
        case "ai": return .ai
        case "executor": return .executor
        case "user": return .user
        case "system": return .system
        default:
            if phase == "act" { return .executor }
            if phase == "plan" && detail == "根据当前画面选择动作" { return .ai }
            return .system
        }
    }
    var retrying: Bool { ["repair","recover"].contains(phase) }
    var issue: Bool {
        retrying || ["review","interrupted","error"].contains(phase)
            || ["unknown","interrupted","partial","stale"].contains(outcome ?? "")
            || ["unknown","partial","unverified"].contains(receipt?.state ?? "")
    }
    var heading: String {
        switch phase {
        case "display": return "观察窗口"
        case "act": return detail.isEmpty ? title : "请求执行 · " + detail
        case "plan": return decision ?? title
        case "repair": return "重试 · " + title
        default: return title
        }
    }
    var explanation: String {
        if let receipt { return receipt.label + " · " + receipt.status }
        if phase == "act" { return "" }
        if phase == "plan" && actor == nil && origin == .ai {return detail + " · 未记录判断内容"}
        if dispatch == "none" { return "未派发输入" + (outcome == "returned" ? "" : " · " + detail) }
        if dispatch == "unknown" { return "未确认是否派发" }
        if dispatch == "partial" { return "仅部分派发" }
        if dispatch == "complete" { return "已派发 · " + detail }
        return detail
    }
    func matches(_ text: String) -> Bool {
        text.isEmpty || [heading, explanation, origin.rawValue, phase, commandID ?? "", receipt?.surface ?? ""]
            .contains { $0.localizedCaseInsensitiveContains(text) }
    }
}

private extension Job {
    var statusColor: Color {
        if active { return .blue }
        if state == "done" { return .green }
        if state == "cancelled" { return .secondary }
        return .orange
    }
    var duration: String? { ended.map { elapsed(max(0,$0-created)) } }
    var events: [TraceEvent] { trace ?? [] }
    func matches(_ text: String, _ stateFilter: String) -> Bool {
        switch stateFilter {
        case "进行中": guard active else {return false}
        case "已完成": guard state == "done" else {return false}
        case "异常": guard ["review","interrupted"].contains(state) || events.contains(where:\.issue) else {return false}
        case "已取消": guard state == "cancelled" else {return false}
        default: break
        }
        if text.isEmpty { return true }
        return [goal, id, model, result, detail, label, sourceAgent ?? "", traceId ?? ""].contains {
            $0.localizedCaseInsensitiveContains(text)
        } || events.contains { $0.matches(text) } || (effects ?? []).contains { $0.label.localizedCaseInsensitiveContains(text) }
    }
}

private struct LogSearch: View {
    let hint: String
    @Binding var text: String
    var body: some View {
        HStack(spacing:6) {
            Image(systemName:"magnifyingglass")
            TextField(hint,text:$text).textFieldStyle(.plain).foregroundStyle(.primary)
            if !text.isEmpty {
                Button { text="" } label: { Image(systemName:"xmark.circle.fill") }
                    .buttonStyle(.plain).accessibilityLabel("清除搜索")
            }
        }.font(.system(size:12)).foregroundStyle(.secondary).padding(.horizontal,9)
            .frame(minHeight:29).background(.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:7))
    }
}

private struct LogFilter: View {
    let values: [String]
    @Binding var selected: String
    var body: some View {
        Menu {
            Picker("筛选",selection:$selected) {
                ForEach(values,id:\.self){ Text($0).tag($0) }
            }
        } label: {
            HStack(spacing:4) {
                Image(systemName:"line.3.horizontal.decrease.circle")
                Text(selected)
                Image(systemName:"chevron.down").font(.system(size:9,weight:.medium))
            }.font(.system(size:12,weight:.medium)).foregroundStyle(selected == values.first ? Color.secondary : .accentColor)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("筛选 · "+selected)
    }
}

struct TaskHistory: View {
    @ObservedObject var model: Console
    @State private var query = ""
    @State private var status = "全部"
    @State private var selection: String?
    private var jobs: [Job] {
        let text = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let matches = model.jobs.filter { $0.matches(text,status) }
        return matches.filter(\.active) + matches.reversed().filter { !$0.active }
    }
    var body: some View {
        let rows = jobs
        let current = rows.first { $0.id == selection } ?? rows.first
        GeometryReader { geometry in
            HStack(spacing:0) {
                VStack(spacing:0) {
                    VStack(spacing:12) {
                        HStack(spacing:7) {
                            Text("任务日志").font(.system(size:19,weight:.semibold))
                            Text("\(rows.count)").monospacedDigit().foregroundStyle(.secondary)
                            Spacer()
                            LogFilter(values:["全部","进行中","异常","已完成","已取消"],selected:$status)
                        }
                        LogSearch(hint:"搜索任务、ID 或日志",text:$query)
                    }.padding(16)
                    Divider()
                    ScrollViewReader { reader in
                        ScrollView {
                            LazyVStack(spacing:3) {
                                ForEach(rows) { job in
                                    row(job, selected:job.id == current?.id).id(job.id)
                                }
                            }.padding(8)
                        }.onChange(of:current?.id) { _, id in
                            if let id { reader.scrollTo(id) }
                        }
                    }
                }.frame(width:min(334,max(230,geometry.size.width * 0.34)))
                    .background(Color(nsColor:.controlBackgroundColor).opacity(0.82))
                Divider()
                if let job = current {
                    TaskLogDetail(model:model,job:job) { id in
                        query=""; status="全部"; selection=id
                    }.id(job.id)
                } else {
                    ContentUnavailableView {
                        Label(model.jobs.isEmpty ? "暂无任务日志":"没有符合条件的任务",systemImage:"text.magnifyingglass")
                    } actions: {
                        if !model.jobs.isEmpty { Button("清除筛选"){query="";status="全部"} }
                    }
                }
            }.background(Color(nsColor:.textBackgroundColor))
        }
        .onChange(of:query){selection=nil}
        .onChange(of:status){selection=nil}
    }
    private func row(_ job:Job, selected:Bool) -> some View {
        Button { selection=job.id } label: {
            VStack(alignment:.leading,spacing:7) {
                HStack(spacing:6) {
                    Circle().fill(job.statusColor).frame(width:7,height:7)
                    Text(job.label).fontWeight(.medium)
                    Spacer()
                    Text(stamp(job.created)).monospacedDigit().foregroundStyle(.secondary)
                }.font(.system(size:11))
                Text(verbatim:job.goal).lineLimit(2).multilineTextAlignment(.leading)
                    .font(.system(size:13,weight:.medium)).lineSpacing(2).frame(maxWidth:.infinity,alignment:.leading)
                HStack(spacing:6) {
                    Text(job.sourceAgent ?? job.model).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if job.retryOf != nil { Image(systemName:"arrow.clockwise") }
                    Text("\(job.events.count) 条")
                    if let time=job.duration { Text("· "+time) }
                }.font(.system(size:11)).foregroundStyle(.secondary)
            }.padding(12).contentShape(Rectangle())
                .background(selected ? Color.accentColor.opacity(0.13) : .clear,in:RoundedRectangle(cornerRadius:9))
                .overlay(alignment:.bottom) { if !selected { Divider().padding(.horizontal,12).opacity(0.55) } }
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// Collapse adjacent identical observations only in the view. Keep every
// timestamp in the journal and allow the operator to inspect the full run.
private struct EventRun: Identifiable {
    let first: TraceEvent
    var rest: [TraceEvent] = []
    var id: Int {first.seq}
    static func group(_ events:[TraceEvent]) -> [Self] {
        var runs: [Self] = []
        for event in events {
            if event.phase == "display", let i=runs.indices.last,
               runs[i].first.phase == event.phase, runs[i].first.detail == event.detail,
               event.seq == runs[i].id + runs[i].rest.count + 1 {
                runs[i].rest.append(event)
            } else {
                runs.append(Self(first:event))
            }
        }
        return runs
    }
}

private struct TaskLogDetail: View {
    @ObservedObject var model: Console
    let job: Job
    let select: (String)->Void
    @State private var query = ""
    @State private var scope = "全部事件"
    @State private var expanded = false
    private var visible: [TraceEvent] {
        job.events.filter { event in
            guard event.matches(query) else {return false}
            switch scope {
            case "全部事件": return true
            case "异常与重试": return event.issue
            default: return event.origin.rawValue == scope
            }
        }
    }
    private var legacy: [TaskEffect] {
        guard !job.events.contains(where:{$0.receipt != nil}) else {return []}
        return (job.effects ?? []).filter { effect in
            let matches = query.isEmpty || [effect.label,effect.surface,effect.status].contains{$0.localizedCaseInsensitiveContains(query)}
            return matches && (scope == "全部事件" || (scope == "异常与重试" && ["unknown","partial","unverified"].contains(effect.state)))
        }
    }
    var body: some View {
        let entries=visible
        let runs=EventRun.group(entries)
        ScrollViewReader { reader in
        VStack(alignment:.leading,spacing:0) {
            header.padding(.horizontal,20).padding(.vertical,17)
            Divider()
            HStack(spacing:10) {
                Text("执行时间线").font(.headline).fixedSize()
                Text("\(entries.count)").foregroundStyle(.secondary).monospacedDigit()
                if runs.count>1 {
                    Button { if let id=runs.last?.id { reader.scrollTo(id,anchor:.bottom) } } label: {
                        Image(systemName:"arrow.down.to.line")
                    }.buttonStyle(.plain).help("跳到最后一条").accessibilityLabel("跳到最后一条")
                }
                Spacer(minLength:0)
                LogSearch(hint:"查找事件",text:$query).frame(maxWidth:170)
                LogFilter(values:["全部事件","异常与重试"]+LogActor.allCases.map(\.rawValue),selected:$scope)
            }.padding(.horizontal,18).padding(.vertical,12)
            Divider()
            ScrollView {
                LazyVStack(alignment:.leading,spacing:0) {
                    if let first=job.events.first, first.seq>1 {
                        Text("旧记录从第 \(first.seq) 条开始").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(runs) { run in
                        if run.rest.isEmpty {
                            LogLine(event:run.first,last:run.id==runs.last?.id)
                        } else {
                            DisclosureGroup {
                                LogLine(event:run.first,last:false)
                                ForEach(run.rest) { event in LogLine(event:event,last:event.id==entries.last?.id) }
                            } label: {
                                Text("连续观察同一窗口 · \(run.rest.count+1) 次").font(.callout)
                                Spacer()
                                Text(stamp(run.first.at,eventTime)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }.padding(.bottom,14)
                        }
                    }
                    if !legacy.isEmpty {
                        Divider().padding(.bottom,10)
                        Text("历史回执 · 未记录时间和操作人").foregroundStyle(.secondary).font(.callout)
                        ForEach(legacy.indices,id:\.self){ i in TaskEffectRow(effect:legacy[i]).padding(.vertical,6) }
                    }
                    if entries.isEmpty && legacy.isEmpty {
                        ContentUnavailableView {
                            Label(job.events.isEmpty && (job.effects ?? []).isEmpty ? "没有分步记录":"没有匹配的事件",systemImage:"doc.text.magnifyingglass")
                        } actions: {
                            if !query.isEmpty || scope != "全部事件" {
                                Button("清除筛选"){query="";scope="全部事件"}
                            }
                        }
                    }
                }.padding(.horizontal,18).padding(.vertical,16)
            }.id(query+scope)
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        }
    }
    private var header: some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:7) {
                Circle().fill(job.statusColor).frame(width:8,height:8)
                Text(job.label).fontWeight(.medium)
                if let time=job.duration {Text("·  "+time).foregroundStyle(.secondary).monospacedDigit()}
                Spacer()
                if job.mode=="teach" {
                    Button("示教材料"){
                      NSWorkspace.shared.open(TeachingSession.folder.appendingPathComponent(job.id))
                    }
                }
                if job.state=="queued" {Button("撤回"){model.withdraw(job.id)}}
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(job.id,forType:.string)
                } label: {
                    Label(String(job.id.prefix(8)),systemImage:"doc.on.doc").monospaced()
                }.buttonStyle(.plain).help("复制任务 ID").foregroundStyle(.secondary)
            }.font(.system(size:12))
            HStack(alignment:.top) {
                Text(verbatim:job.goal).font(.system(size:17,weight:.semibold)).lineSpacing(3)
                    .lineLimit(expanded ? 6:2).textSelection(.enabled).help(job.goal)
                if job.goal.count>30 {
                    Button {expanded.toggle()} label: {Image(systemName:expanded ? "chevron.up":"chevron.down")}
                        .buttonStyle(.plain).accessibilityLabel("展开任务")
                }
            }
            Text([stamp(job.created),job.sourceAgent.map{"来自 "+$0},"配置 "+(job.model)].compactMap{$0}.joined(separator:"   ·   "))
                .font(.system(size:12)).foregroundStyle(.secondary).textSelection(.enabled)
            if !job.detail.isEmpty && job.detail != job.label {
                Label(job.detail,systemImage:job.state=="done" ? "checkmark.circle":"info.circle")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled).help(job.detail)
            }
            if !model.status.isEmpty {Text(model.status).foregroundStyle(.orange).lineLimit(2)}
            if let parent=job.retryOf ?? job.continuationOf {
                Button((job.retryOf == nil ? "承接任务 ":"重试自 ")+String(parent.prefix(8))){select(parent)}
                    .buttonStyle(.link).disabled(!model.jobs.contains{$0.id==parent})
            }
            if let retry=model.jobs.first(where:{$0.retryOf==job.id}) {
                Button("查看后续重试 "+String(retry.id.prefix(8))){select(retry.id)}.buttonStyle(.link)
            }
        }
    }
}

private struct LogLine: View {
    let event: TraceEvent
    let last: Bool
    private var ink: Color {
        if event.issue {return .orange}
        if event.phase == "done" {return .green}
        return event.origin.color
    }
    private var timing: [String] {
        guard let t=event.timing else {return []}
        return [t.firstPostMs.map{"首次派发 +\($0) ms"}, t.lastUpMs.map{"释放 +\($0) ms"},
                t.observeStartMs.map{"开始回读 +\($0) ms"},t.nativeMs.map{"原生总计 \($0) ms"}].compactMap{$0}
    }
    var body: some View {
        HStack(alignment:.top,spacing:9) {
            VStack(alignment:.trailing,spacing:5) {
                Text(stamp(event.at,eventTime)).font(.system(size:11,design:.monospaced))
                if let ms=event.receipt?.ms {
                    Text(elapsed(Double(ms))).help("回执记录的操作耗时")
                } else if let end=event.end, end>event.at {
                    Text(elapsed(end-event.at)).help("到下一事件的间隔")
                } else if event.end == nil {Text("进行中")}
            }.font(.caption).monospacedDigit().foregroundStyle(.secondary).padding(.top,3)
            Color.clear.frame(width:12).overlay(alignment:.top) {
                VStack(spacing:3) {
                    Circle().fill(ink).frame(width:8,height:8).padding(.top,6)
                    if !last { Rectangle().fill(Color.secondary.opacity(0.22)).frame(width:1) }
                }
            }
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:7) {
                    Text(event.origin.rawValue).font(.system(size:11,weight:.medium)).foregroundStyle(event.origin.color)
                        .padding(.horizontal,6).padding(.vertical,2)
                        .background(event.origin.color.opacity(0.11),in:RoundedRectangle(cornerRadius:4)).fixedSize()
                    Text(event.heading).font(.system(size:13,weight:.semibold)).textSelection(.enabled)
                    Spacer(minLength:0)
                    if event.step>0 { Text("步骤 \(event.step)").font(.caption).foregroundStyle(.secondary) }
                }
                if !event.explanation.isEmpty {
                    Text(verbatim:event.explanation).font(.system(size:12)).lineSpacing(2)
                        .foregroundStyle(event.issue ? Color.primary : .secondary).textSelection(.enabled)
                }
                if let r=event.receipt, !r.surface.isEmpty {Text(r.surface).font(.caption).foregroundStyle(.secondary)}
                if event.commandID != nil || !timing.isEmpty {
                    DisclosureGroup("指令详情") {
                        VStack(alignment:.leading,spacing:4) {
                            if let id=event.commandID { Text(id).monospaced() }
                            if !timing.isEmpty {Text(timing.joined(separator:" · "))}
                            if let result=event.outcome {Text("回执 "+result+" · 输入释放 "+(event.release ?? "无记录"))}
                        }.textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                    }.font(.caption).foregroundStyle(.secondary)
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,20)
        }.fixedSize(horizontal:false,vertical:true)
    }
}
