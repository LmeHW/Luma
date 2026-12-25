#!/usr/bin/env python3
"""Build the Life OS app locally without an Apple developer account."""
from pathlib import Path
import subprocess, plistlib, shutil, argparse, json, uuid

repo = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--output', type=Path, default=repo / '.build-local/artifacts')
args = parser.parse_args()
source = repo / 'WidgetToDo'
staging = repo / '.build-local' / 'sources'
staging.mkdir(parents=True, exist_ok=True)
for p in staging.glob('*.swift'):
    p.unlink()
# Keep workspace-specific IDs out of the tracked sources and fixture tests.
local = repo / 'LifeOS.local.json'
example = json.loads((repo / 'LifeOS.example.json').read_text())
workspace = json.loads(local.read_text()) if local.is_file() else example
if workspace.keys() != example.keys():
    parser.error('LifeOS.local.json must contain the same keys as LifeOS.example.json')
if not local.is_file():
    print('Using example IDs. Configure LifeOS.local.json before connecting to Notion.')
for p in source.rglob('*.swift'):
    # Previews are Xcode tooling only; keep application sources unchanged.
    kept, skipping, depth = [], False, 0
    for line in p.read_text().splitlines(keepends=True):
        if line.lstrip().startswith('#Preview'):
            skipping, depth = True, 0
        if skipping:
            depth += line.count('{') - line.count('}')
            if depth == 0:
                skipping = False
        else:
            kept.append(line)
    (staging / p.name).write_text(''.join(kept))
# The macOS 27 CLT SDK references SwiftUI macro plugins supplied only by Xcode.
# Use the already installed macOS 26.5 SDK on this machine.
sdk = Path('/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk')
if not sdk.exists():
    sdk = Path(subprocess.check_output(['xcrun', '--show-sdk-path'], text=True).strip())
app = args.output.resolve() / 'Luma.app'
mac, resources = app / 'Contents/MacOS', app / 'Contents/Resources'
mac.mkdir(parents=True, exist_ok=True)
resources.mkdir(parents=True, exist_ok=True)
subprocess.run(['swiftc', '-sdk', str(sdk), '-parse-as-library', '-swift-version', '5',
                '-target', 'arm64-apple-macosx15.0', '-module-cache-path', str(repo / '.build-local/module-cache'),
                *map(str, sorted(staging.glob('*.swift'))), '-o', str(mac / 'WidgetToDo'), '-lsqlite3'], check=True)
(resources / 'LifeOS.json').write_text(json.dumps({key: str(uuid.UUID(value)) for key, value in workspace.items()}))
shutil.copytree(source / 'RichEditor', resources / 'RichEditor', dirs_exist_ok=True)
for p in source.glob('*.lproj'):
    shutil.copytree(p, resources / p.name, dirs_exist_ok=True)
for p in (repo / 'LocalBuildResources').iterdir():
    shutil.copy2(p, resources / p.name)
plist = dict(CFBundleExecutable='WidgetToDo', CFBundleIdentifier='com.xiaofengchen.WidgetToDo.LifeOS',
             CFBundleName='Luma', CFBundleDisplayName='Luma', CFBundlePackageType='APPL',
             CFBundleShortVersionString='1.7.0', CFBundleVersion='50', LSMinimumSystemVersion='15.0',
             LSUIElement=True, NSPrincipalClass='NSApplication', NSHighResolutionCapable=True,
             CFBundleIconFile='AppIcon')
with (app / 'Contents/Info.plist').open('wb') as f:
    plistlib.dump(plist, f)
subprocess.run(['codesign', '--force', '--deep', '--sign', '-', str(app)], check=True)
print(app)
