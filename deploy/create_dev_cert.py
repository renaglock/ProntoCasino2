"""Create a local test CA and HTTPS certificate. Never commit the private keys.
Usage: python3 deploy/create_dev_cert.py [Mac-LAN-IP] [Mac-hostname.local]
Trust only ca.crt on test devices; no TLS bypass is added to the application.
"""
import ipaddress
import os
from pathlib import Path
import shutil
import subprocess
import sys

root=Path(__file__).resolve().parent/'certs'
root.mkdir(exist_ok=True,mode=0o700)
openssl=shutil.which('openssl')
homebrew=Path('/opt/homebrew/opt/openssl@3/bin/openssl')
if homebrew.exists(): openssl=str(homebrew)
if not openssl: raise SystemExit('Install OpenSSL first')
os.umask(0o077)
def run(*args): subprocess.run([openssl,*args],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE)
if not (root/'ca.key').exists():
    run('req','-x509','-newkey','rsa:2048','-sha256','-nodes','-days','30','-keyout',str(root/'ca.key'),'-out',str(root/'ca.crt'),'-subj','/CN=Pronto Casino Local Test CA','-addext','basicConstraints=critical,CA:TRUE','-addext','keyUsage=critical,keyCertSign,cRLSign')
names=['localhost','127.0.0.1',*sys.argv[1:]]
sans=[]
for name in names:
    try: ipaddress.ip_address(name); kind='IP'
    except ValueError:
        if not name or any(c not in 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-' for c in name):
            raise SystemExit('Invalid hostname')
        kind='DNS'
    sans.append(f'{kind}:{name}')
(root/'server.ext').write_text('basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature,keyEncipherment\nextendedKeyUsage=serverAuth\nsubjectAltName='+','.join(sans)+'\n')
run('req','-new','-newkey','rsa:2048','-sha256','-nodes','-keyout',str(root/'server.key'),'-out',str(root/'server.csr'),'-subj','/CN=localhost')
run('x509','-req','-in',str(root/'server.csr'),'-CA',str(root/'ca.crt'),'-CAkey',str(root/'ca.key'),'-CAcreateserial','-out',str(root/'server.crt'),'-days','30','-sha256','-extfile',str(root/'server.ext'))
print('Created local HTTPS certificates in',root)
print('Names:',', '.join(names))
