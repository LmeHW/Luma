#!/usr/bin/env python3
from pathlib import Path
import subprocess, os
repo=Path(__file__).resolve().parents[1]
sdk='/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk'
cache=repo/'.build-local/module-cache'
binary=repo/'.build-local/lifeos-smoke'
sources=[repo/'Tests/LifeOSSmokeTests/main.swift',repo/'WidgetToDo/LifeOSService.swift',*sorted((repo/'WidgetToDo/Core').rglob('*.swift'))]
subprocess.run(['swiftc','-parse-as-library','-swift-version','5','-sdk',sdk,'-module-cache-path',str(cache),*map(str,sources),'-o',str(binary),'-lsqlite3'],check=True)
subprocess.run([str(binary)],check=True)
env={**os.environ,'CLANG_MODULE_CACHE_PATH':str(cache),'SDKROOT':sdk}
subprocess.run(['swift','run','--disable-sandbox','--package-path',str(repo),'--scratch-path',str(repo/'.build-local/spm'),'-Xswiftc','-module-cache-path','-Xswiftc',str(cache),'NotionFloatCoreSmokeTests'],env=env,check=True)
