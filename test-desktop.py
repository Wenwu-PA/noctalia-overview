import os,subprocess,tempfile,time
from pathlib import Path
with tempfile.TemporaryDirectory() as d:
 p=Path(d)
 log=p/'sunshine/sunshine.log'
 log.parent.mkdir()
 log.write_text("Info: CLIENT DISCONNECTED\n")
 spawn=p/'flatpak-spawn'
 spawn.write_text('#!/bin/sh\necho "$3"\n')
 spawn.chmod(0o755)
 env=dict(os.environ,XDG_CONFIG_HOME=d,PATH=d+':'+os.environ['PATH'])
 for name,action in [('phone','--phone-start'),('mac','--mac-start'),('unknown','')]:
  env['SUNSHINE_CLIENT_NAME']=name
  assert subprocess.check_output(['bash','sunshine-hook','start'],env=env,text=True).strip()==action
 for n in [1,2]:
  child=subprocess.Popen(['bash','sunshine-hook','session'],env=env)
  time.sleep(.2)
  assert child.poll() is None
  with log.open('a') as f:
   f.write("Info: CLIENT CONNECTED\n"*n)
   f.flush()
   for i in range(n):
    assert child.poll() is None
    f.write("Info: CLIENT DISCONNECTED\n")
    f.flush()
    time.sleep(.2)
  assert child.wait(timeout=3)==0
 print("Desktop lifecycle and client routing OK")
