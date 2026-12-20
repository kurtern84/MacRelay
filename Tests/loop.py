import os, subprocess, socketserver, threading, time, resource
from pathlib import Path
job=Path(os.environ["M4_JOB"])
peers=set()
lock=threading.Lock()
events=[]
class Peer(socketserver.StreamRequestHandler):
 def send(self,s):
  self.wfile.write((s+"\r\n").encode())
 def handle(self):
  nick=""
  try:
   for b in self.rfile:
    s=b.decode().strip()
    if self.request.getsockname()[0]=="::1" or s.upper().startswith("PASS "):
     events.append("changed-host-"+s.split()[0])
    if s.startswith("NICK "): nick=s.split()[1]
    elif s=="CAP LS 302": self.send(":local CAP * LS :server-time message-tags batch znc.in/self-message echo-message")
    elif s.startswith("CAP REQ"): self.send(":local CAP * ACK :"+s.split(":",1)[1])
    elif s=="CAP END":
     self.wfile.write(b":local 00"); time.sleep(.02)
     self.send("1 "+nick+" :welcome");self.send("PING :local")
     events.append("reg")
    elif s.startswith("PONG"):events.append("pong")
    elif s.startswith("JOIN "):
     events.append("join")
     self.send(":"+nick+"!user@local JOIN :#qa")
     self.send(":local 353 "+nick+" = #qa :qaMac qaPhone")
     self.send(":local MODE #qa +bov *!*@example.invalid qaMac qaPhone")
     for day in ["01","02"]:
      self.send(":local BATCH +b znc.in/playback #qa")
      self.send("@batch=b;msgid="+day+";time=2026-05-"+day+"T11:15:00.000Z :qa!u@local PRIVMSG #qa :repeat")
      self.send(":local BATCH -b")
     with lock: peers.add(self)
    elif s.startswith("PRIVMSG"):
     with lock:
      for p in peers:p.send(":"+nick+"!user@local "+s)
    elif s=="QASTALE":
     self.wfile.write(b"FIRST\r\nSECOND\r\n")
     return
    elif s=="QAEOF":return
  finally:
   with lock: peers.discard(self)
with socketserver.ThreadingTCPServer(("127.0.0.1",0),Peer) as server:
 server.daemon_threads=True
 threading.Thread(target=server.serve_forever,daemon=True).start()
 import socket
 class IPv6Server(socketserver.ThreadingTCPServer):
  address_family=socket.AF_INET6
 with IPv6Server(("::1",server.server_address[1]),Peer) as other:
  other.daemon_threads=True
  threading.Thread(target=other.serve_forever,daemon=True).start()
  result=subprocess.run([str(job/"exercise"),str(server.server_address[1])],timeout=23,capture_output=True,text=True)
  other.shutdown()
 print(result.stdout,result.stderr[:900],result.returncode)
 (job/"loop.txt").write_text(result.stdout+str({k:events.count(k) for k in set(events)}))
 print({k:events.count(k) for k in set(events)})
 if result.returncode or any(k.startswith("changed-host") for k in events) or "pong" not in events:raise SystemExit(1)
 server.shutdown()
