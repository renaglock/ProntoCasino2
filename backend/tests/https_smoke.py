"""Real HTTPS + SSE check using two independent authenticated clients.
Run from repository root with the demo HTTPS server running.
"""
import json
import ssl
import threading
from pathlib import Path
import httpx

ROOT=Path(__file__).resolve().parents[2]
context=ssl.create_default_context(cafile=str(ROOT/'deploy/certs/ca.crt'))
base='https://localhost:8443/api/v1'

def session(email,password):
    c=httpx.Client(base_url=base,verify=context,timeout=15)
    r=c.post('/auth/login',json={'email':email,'password':password});r.raise_for_status()
    c.headers['Authorization']='Bearer '+r.json()['access_token']
    return c

student=session('renato@uct.cl','Renato2026!')
cashier=session('cristian@uct.cl','Cristian2026!')
admin=session('admin@uct.cl','Admin2026!')
created=admin.post('/admin/products',json={'name':'Prueba HTTPS E2E','category':'Menú Normal','price':100,'stock':1})
created.raise_for_status();pid=created.json()['id']
ready=threading.Event();done=threading.Event();seen=[];failures=[]

def listen():
    try:
        with student.stream('GET','/events') as response:
            response.raise_for_status()
            for line in response.iter_lines():
                if line.startswith('data: '):
                    payload=json.loads(line[6:]);ready.set();seen.append(payload)
                    if payload.get('kind')=='order.delivered' and payload.get('order_id')==oid:
                        done.set();return
    except Exception as exc:
        failures.append(str(exc));ready.set()

r=student.post('/orders',headers={'Idempotency-Key':pid+'-order'},json={'items':[{'product_id':pid,'quantity':1}],'payment_method':'wallet'})
r.raise_for_status();oid=r.json()['id']
thread=threading.Thread(target=listen,daemon=True);thread.start()
assert ready.wait(10) and not failures,failures
code=student.get('/orders/'+oid+'/pickup-code').json()['code']
resolved=cashier.post('/cashier/resolve-code',json={'code':code});resolved.raise_for_status()
assert resolved.json()['id']==oid
for status in ('confirmed','ready'):
    cashier.patch('/cashier/orders/'+oid+'/status',json={'status':status}).raise_for_status()
verification=cashier.post('/cashier/pickup-verifications',json={'code':code,'order_id':oid});verification.raise_for_status()
cashier.post('/cashier/orders/'+oid+'/deliver',headers={'Idempotency-Key':pid+'-deliver'},json={'verification_token':verification.json()['verification_token']}).raise_for_status()
assert done.wait(10),('No live delivery event',failures,seen)
assert student.get('/orders/'+oid).json()['status']=='delivered'
admin.patch('/admin/products/'+pid,json={'active':False}).raise_for_status()
thread.join(timeout=2)
for c in (student,cashier,admin):
    c.post('/auth/logout');c.close()
print('PASS: verified HTTPS, independent student/cashier sessions, QR, delivery and live SSE update')
