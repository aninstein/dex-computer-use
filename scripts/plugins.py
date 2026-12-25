"""Synchronize the lightweight marketplace plugins and assemble distribution archives."""
import hashlib
import json
import plistlib
import shutil
import tarfile
from pathlib import Path
from tempfile import TemporaryDirectory

root = Path(__file__).resolve().parents[1]
out = root / 'output/release'
manifest = json.loads((root / '.codex-plugin/plugin.json').read_text())
name, version = manifest['name'], manifest['version']
source = './plugins/' + name
plugin = root / source
author = {'name': 'aninstein'}
meta = {k: manifest[k] for k in ('name', 'version', 'description', 'license')}
meta['author'] = author
market = 'dex-local'


def write(file, data):
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(json.dumps(data, ensure_ascii=False, indent=2) + '\n')


def sync():
    for path in ('plugin.json', 'package.json', 'package-lock.json'):
        info = json.loads((root/path).read_text())
        assert (info['name'], info['version']) == (name, version), path
    assert plistlib.loads((root/'resources/Info.plist').read_bytes())['CFBundleShortVersionString'] == version
    write(root / '.agents/plugins/marketplace.json', {
        'name': market, 'interface': {'displayName': 'Dex'},
        'plugins': [dict(name=name, source=dict(source='local', path=source),
                         policy=dict(installation='AVAILABLE', authentication='ON_INSTALL'),
                         category='Productivity')]})
    write(root / '.claude-plugin/marketplace.json', {
        'name': market, 'owner': author,
        'plugins': [dict(name=name, version=version, description=meta['description'], source=source)]})
    write(plugin / '.codex-plugin/plugin.json', dict(manifest, author=author, mcpServers='./codex.mcp.json'))
    write(plugin / 'codex.mcp.json', {'mcpServers': {'dex': dict(type='stdio', command='./dex-mcp', args=[], cwd='.')}})
    write(plugin / '.claude-plugin/plugin.json', meta)
    write(plugin / '.trae-plugin/plugin.json', dict(meta, skills='./skills/', mcp='./.mcp.json', interface=manifest['interface']))
    write(plugin / '.mcp.json', {'mcpServers': {'dex': dict(type='stdio', command='${CLAUDE_PLUGIN_ROOT}/dex-mcp', args=[])}})
    for file in [*root.glob('skills/*/SKILL.md'), *root.glob('examples/*.json'), root/'examples/stock.html',
                 root/'resources/Brand/light.svg', root/'LICENSE', root/'NOTICE.md']:
        dest = plugin / file.relative_to(root)
        dest.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(file, dest)
    guide = (root/'README.md').read_text().split('## 从探索到交付\n', 1)[1].split('## 测试', 1)[0]
    (plugin/'README.md').write_text('# Dex 指令链参考\n\n' + guide.replace('npm ci --ignore-scripts\n', '').rstrip() + '\n')


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def pack():
    runtime = out / f'dex-runtime-{version}-macos-arm64.tar.gz'
    assert (plugin/'runtime.lock').read_text().split() == [version, digest(runtime)]
    bundle = out / f'{name}-plugins-{version}.tar.gz'
    dsh = out / f'dsh-{name}-{version}.tgz'
    with TemporaryDirectory() as temp:
        folder = Path(temp)/'package'
        shutil.copytree(plugin, folder, ignore=shutil.ignore_patterns('.*', 'codex.mcp.json'))
        (folder/'bridge').mkdir()
        for file in ('dsh.mjs', 'tool.mjs'):
            shutil.copy(root/'bridge'/file, folder/'bridge')
        write(folder/'package.json', dict(meta, name='dsh-'+name, type='module', os=['darwin'],
              exports={'.':'./bridge/dsh.mjs', './package.json':'./package.json'},
              bin={'dex':'./dex', 'dex-mcp':'./dex-mcp'}, dsh={'bundle':{'patch':'./cordis.patch.yml'}}))
        (folder/'cordis.patch.yml').write_text(f'- insert:\n    - id: {name}\n      name: dsh-{name}\n')
        with tarfile.open(dsh, 'w:gz') as tar:
            tar.add(folder, 'package')
    with tarfile.open(bundle, 'w:gz') as tar:
        for path in ('.agents/plugins/marketplace.json', '.claude-plugin/marketplace.json', 'plugins/'+name, 'scripts/install'):
            tar.add(root/path, 'dex-plugins/'+path.removeprefix('scripts/'))
    (out/'SHA256SUMS').write_text(''.join(f'{digest(f)}  {f.name}\n' for f in (bundle, dsh, runtime)))


if __name__ == '__main__':
    sync()
    pack()
