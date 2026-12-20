import subprocess,threading,socket,ssl,os
from pathlib import Path
job=Path(os.environ["M4_JOB"])
import hashlib
os.umask(0o077)
subprocess.run(["openssl","req","-x509","-newkey","rsa:2048","-nodes","-days","1","-subj","/CN=wrong.invalid","-keyout",str(job/"qa-only.key"),"-out",str(job/"qa-only.pem")],check=True,stderr=subprocess.PIPE)
ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain(str(job/"qa-only.pem"),str(job/"qa-only.key"))
with socket.socket() as s:
 s.bind(("127.0.0.1",0));s.listen(2);s.settimeout(8)
 def serve():
  for n in range(3):
   conn,_=s.accept()
   with conn:
    try:
     with ctx.wrap_socket(conn,server_side=True) as stream: stream.recv(1)
    except OSError:pass
 t=threading.Thread(target=serve,daemon=True);t.start()
 pin=hashlib.sha256(ssl.PEM_cert_to_DER_cert((job/"qa-only.pem").read_text())).hexdigest()
 for setting,value in [("default",""),("wrong","0"*64),("match",pin)]:
  r=subprocess.run([str(job/"tls"),str(s.getsockname()[1]),value],timeout=9,capture_output=True,text=True)
  print(setting,r.returncode,r.stdout.strip())
  (job/(setting+".txt")).write_text(r.stdout)
  assert r.returncode == 0 and r.stdout.strip() == ("ready" if setting == "match" else "rejected")
