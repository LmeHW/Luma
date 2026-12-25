from pathlib import Path
import subprocess
repo=Path(__file__).resolve().parents[1]
sources=sorted((repo/'.build-local/sources').glob('*.swift'))
sources=[p for p in sources if p.name!='WidgetToDoApp.swift']
subprocess.run(['swiftc','-parse-as-library','-swift-version','5','-sdk','/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk','-module-cache-path',str(repo/'.build-local/module-cache'),*map(str,sources),str(repo/'Tests/ProjectWorkflowSmokeTests/main.swift'),'-o',str(repo/'.build-local/project-workflow-smoke'),'-lsqlite3'],check=True)
subprocess.run([str(repo/'.build-local/project-workflow-smoke')],check=True)
