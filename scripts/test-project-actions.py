from pathlib import Path
import subprocess
repo=Path(__file__).resolve().parents[1]
sources=[repo/'WidgetToDo/LifeOSService.swift',*sorted((repo/'WidgetToDo/Core').rglob('*.swift'))]
subprocess.run(['swiftc','-parse-as-library','-swift-version','5','-sdk','/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk','-module-cache-path',str(repo/'.build-local/module-cache'),*map(str,sources),str(repo/'Tests/ProjectActionSmokeTests/main.swift'),'-o',str(repo/'.build-local/project-action-smoke'),'-lsqlite3'],check=True)
subprocess.run([str(repo/'.build-local/project-action-smoke')],check=True)
