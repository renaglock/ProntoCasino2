from concurrent.futures import ThreadPoolExecutor
from threading import Barrier

import pytest
from fastapi.testclient import TestClient
from app.main import create_app
from app.services import visible_events


@pytest.fixture
def api(tmp_path):
    app=create_app(str(tmp_path/'test.db'),demo=True)
    with TestClient(app) as client:
        yield client,app.state.db


def auth(client,email='renato@uct.cl',password='Renato2026!'):
    r=client.post('/api/v1/auth/login',json=dict(email=email,password=password))
    assert r.status_code==200,r.text
    return {'Authorization':'Bearer '+r.json()['access_token']}


def order(client,h,key='order-key-1',items=None):
    return client.post('/api/v1/orders',headers={**h,'Idempotency-Key':key},json={
        'items':items or [{'product_id':'MENU-01','quantity':1}], 'payment_method':'card','card_id':client.get('/api/v1/wallet',headers=h).json()['cards'][0]['id']})


def test_complete_flow_and_permissions(api):
    c,db=api
    student=auth(c)
    cashier=auth(c,'cristian@uct.cl','Cristian2026!')
    other=auth(c,'estudiante2@uct.cl','Estudiante2026!')
    r=order(c,student)
    assert r.status_code==201,r.text
    o=r.json(); oid=o['id']
    assert o['payment']['is_simulated'] is True
    assert 'pickup_code' not in o
    assert o['order_code']=='A-001'
    replay=order(c,student).json()
    assert (replay['id'],replay['order_code'])==(oid,o['order_code'])
    assert c.get(f'/api/v1/orders/{oid}',headers=other).status_code==404
    assert c.get('/api/v1/cashier/orders',headers=student).status_code==403
    assert c.post('/api/v1/admin/products/MENU-01/stock-adjustments',headers=cashier,json={'delta':1}).status_code==403
    code=c.get(f'/api/v1/orders/{oid}/pickup-code',headers=student).json()['code']
    assert c.post('/api/v1/cashier/resolve-code',headers=cashier,json={'code':code}).json()['id']==oid
    delivery={**cashier,'Idempotency-Key':'delivery-key-1'}
    assert c.post(f'/api/v1/cashier/orders/{oid}/deliver',headers=delivery,json={'verification_token':'missing-verification-token'}).status_code==409
    for status in ('confirmed','ready'):
        assert c.patch(f'/api/v1/cashier/orders/{oid}/status',headers=cashier,json={'status':status}).status_code==200
    verification=c.post('/api/v1/cashier/pickup-verifications',headers=cashier,json={'code':code,'order_id':oid}).json()
    for _ in range(2):
        assert c.post(f'/api/v1/cashier/orders/{oid}/deliver',headers=delivery,json={'verification_token':verification['verification_token']}).json()['status']=='delivered'
    assert c.post('/api/v1/cashier/resolve-code',headers=cashier,json={'code':code}).status_code==409
    assert c.get(f'/api/v1/orders/{oid}',headers=student).json()['status']=='delivered'
    events=visible_events(db,{'id':'EST-01','role':'client'},0)
    assert any(e['kind']=='order.delivered' for e in events)
    assert all(e['order_id'] is None for e in visible_events(db,{'id':'EST-02','role':'client'},0))


def test_last_unit_is_atomic(api):
    c,db=api
    h1,h2=auth(c),auth(c,'estudiante2@uct.cl','Estudiante2026!')
    with db.connect(write=True) as conn: conn.execute("UPDATE products SET stock=1 WHERE id='MENU-01'")
    barrier=Barrier(2)
    def buy(pair):
        barrier.wait()
        return order(c,pair[0],pair[1]).status_code
    with ThreadPoolExecutor(max_workers=2) as pool:
        statuses=list(pool.map(buy,[(h1,'parallel-key-1'),(h2,'parallel-key-2')]))
    assert sorted(statuses)==[201,409]
    with db.connect() as conn:
        assert conn.execute("SELECT stock FROM products WHERE id='MENU-01'").fetchone()[0]==0
        assert conn.execute('SELECT COUNT(*) FROM orders').fetchone()[0]==1


def test_rollback_prices_validation_and_idempotency(api):
    c,db=api; h=auth(c)
    with db.connect() as conn: before=conn.execute("SELECT stock FROM products WHERE id='MENU-01'").fetchone()[0]
    assert order(c,h,items=[{'product_id':'MENU-01','quantity':1},{'product_id':'missing','quantity':1}]).status_code==409
    with db.connect() as conn: assert conn.execute("SELECT stock FROM products WHERE id='MENU-01'").fetchone()[0]==before
    assert order(c,h,items=[{'product_id':'MENU-01','quantity':0}]).status_code==422
    assert order(c,h,items=[{'product_id':'MENU-01','quantity':1}]*2).status_code==422
    assert order(c,h).status_code==201
    assert order(c,h,items=[{'product_id':'MENU-01','quantity':2}]).status_code==409
    assert order(c,h,'order-key-2',items=[{'product_id':'MENU-01','quantity':1,'price':1}]).status_code==422


def test_auth_refresh_logout_and_persistence(api):
    c,db=api
    assert c.get('/api/v1/products').status_code==401
    assert c.post('/api/v1/auth/login',json={'email':'renato@uct.cl','password':'bad'}).status_code==401
    login=c.post('/api/v1/auth/login',json={'email':'renato@uct.cl','password':'Renato2026!'}).json()
    fresh=c.post('/api/v1/auth/refresh',json={'refresh_token':login['refresh_token']})
    assert fresh.status_code==200
    assert c.post('/api/v1/auth/refresh',json={'refresh_token':login['refresh_token']}).status_code==401
    h={'Authorization':'Bearer '+fresh.json()['access_token']}
    oid=order(c,h).json()['id']
    with TestClient(create_app(db.path,demo=False)) as restarted:
        assert restarted.get(f'/api/v1/orders/{oid}',headers=h).status_code==200
    assert c.post('/api/v1/auth/logout',headers=h).status_code==200
    assert c.get('/api/v1/me',headers=h).status_code==401


def test_admin_catalog(api):
    c,db=api; h=auth(c,'admin@uct.cl','Admin2026!')
    p=c.post('/api/v1/admin/products',headers=h,json=dict(name='Prueba',category='Bebidas',price=100,stock=2))
    assert p.status_code==201,p.text
    pid=p.json()['id']
    assert c.patch('/api/v1/admin/products/'+pid,headers=h,json={'price':200,'active':False}).status_code==200
    assert c.post(f'/api/v1/admin/products/{pid}/stock-adjustments',headers=h,json={'delta':-3}).status_code==409
    assert any(p['id']==pid and not p['active'] for p in c.get('/api/v1/products?include_inactive=true',headers=h).json())


def test_concurrent_retries_create_one_order(api):
    c,db=api; h=auth(c)
    barrier=Barrier(2)
    def buy(_):
        barrier.wait()
        result=order(c,h,'same-retry-key')
        assert result.status_code==201
        return result.json()['id']
    with ThreadPoolExecutor(max_workers=2) as pool:
        ids=list(pool.map(buy,range(2)))
    assert ids[0]==ids[1]
    with db.connect() as conn:
        assert conn.execute('SELECT COUNT(*) FROM orders').fetchone()[0]==1
        assert conn.execute("SELECT stock FROM products WHERE id='MENU-01'").fetchone()[0]==3


def test_guest_offer_and_historical_price(api):
    c,db=api
    admin=auth(c,'admin@uct.cl','Admin2026!')
    first=c.post('/api/v1/auth/guest').json()
    second=c.post('/api/v1/auth/guest').json()
    assert first['user']['id'] != second['user']['id']
    guest={'Authorization':'Bearer '+first['access_token']}
    other={'Authorization':'Bearer '+second['access_token']}
    path='/api/v1/admin/products/MENU-01'
    assert c.patch(path,headers=guest,json={'offer_price':1200}).status_code==403
    assert c.patch(path,headers=admin,json={'offer_price':1200,'offer_label':'Oferta de prueba'}).status_code==200
    result=order(c,guest).json()
    assert result['total']==1200
    assert result['items'][0]['unit_price']==1200
    assert c.get('/api/v1/orders/'+result['id'],headers=other).status_code==404
    assert c.patch(path,headers=admin,json={'price':1000}).status_code==422
    assert c.patch(path,headers=admin,json={'offer_price':None}).status_code==200
    assert c.get('/api/v1/orders/'+result['id'],headers=guest).json()['total']==1200
    with db.connect() as con:
        assert con.execute('SELECT price FROM products WHERE id=?',('MENU-01',)).fetchone()[0]==4800
    stats=c.get('/api/v1/admin/statistics?period=all',headers=admin)
    assert stats.status_code==200
    assert stats.json()['median_ticket']>=0
    assert stats.json()['standard_deviation']>=0



def ready_order(c,student,cashier,key='ready-order-key'):
    o=order(c,student,key).json()
    for status in ('confirmed','ready'):
        assert c.patch('/api/v1/cashier/orders/'+o['id']+'/status',headers=cashier,json={'status':status}).status_code==200
    code=c.get('/api/v1/orders/'+o['id']+'/pickup-code',headers=student).json()['code']
    return o,code


def verification(c,cashier,oid,code):
    result=c.post('/api/v1/cashier/pickup-verifications',headers=cashier,json={'code':code,'order_id':oid})
    assert result.status_code==200,result.text
    return {'verification_token':result.json()['verification_token']}


def test_qr_required_scoped_and_expiring(api):
    c,db=api
    student=auth(c);cashier=auth(c,'cristian@uct.cl','Cristian2026!')
    admin=auth(c,'admin@uct.cl','Admin2026!')
    another_session=auth(c,'cristian@uct.cl','Cristian2026!')
    o,code=ready_order(c,student,cashier)
    o2,code2=ready_order(c,student,cashier,'another-ready-key')
    path='/api/v1/cashier/orders/'+o['id']+'/deliver'
    headers={**cashier,'Idempotency-Key':'deliver-qr-key'}
    assert c.post(path,headers=headers).status_code==422
    assert c.post(path,headers=headers,json={'verification_token':'not-a-valid-qr-proof'}).status_code==409
    assert c.post('/api/v1/cashier/pickup-verifications',headers=student,json={'code':code}).status_code==403
    assert c.post('/api/v1/cashier/pickup-verifications',headers=cashier,json={'code':'not-a-valid-qr-code'}).status_code==404
    assert c.post('/api/v1/cashier/pickup-verifications',headers=cashier,json={'code':code2,'order_id':o['id']}).status_code==409
    proof=verification(c,cashier,o['id'],code)
    for wrong_user in (admin,another_session):
        assert c.post(path,headers={**wrong_user,'Idempotency-Key':'wrong-actor-key'},json=proof).status_code==409
    assert c.post('/api/v1/cashier/orders/'+o2['id']+'/deliver',headers=headers,json=proof).status_code==409
    with db.connect(write=True) as conn:conn.execute('UPDATE pickup_verifications SET expires_at=0')
    assert c.post(path,headers=headers,json=proof).status_code==409
    proof=verification(c,cashier,o['id'],code)
    assert c.post(path,headers=headers,json=proof).json()['status']=='delivered'
    assert c.post(path,headers=headers,json=proof).json()['status']=='delivered'
    assert c.post(path,headers={**cashier,'Idempotency-Key':'different-delivery-key'},json=proof).status_code==409
    assert c.post('/api/v1/cashier/pickup-verifications',headers=cashier,json={'code':code}).status_code==409
    with db.connect() as conn:
        assert conn.execute("SELECT COUNT(*) FROM order_events WHERE order_id=? AND kind='order.delivered'",(o['id'],)).fetchone()[0]==1


@pytest.mark.parametrize('delivered',[False,True])
def test_cancel_and_refund_audit(api,delivered):
    c,db=api
    student=auth(c);cashier=auth(c,'cristian@uct.cl','Cristian2026!');admin=auth(c,'admin@uct.cl','Admin2026!')
    o,code=ready_order(c,student,cashier)
    proof=verification(c,cashier,o['id'],code)
    path='/api/v1/cashier/orders/'+o['id']
    if delivered:
        assert c.post(path+'/deliver',headers={**cashier,'Idempotency-Key':'deliver-refund-key'},json=proof).status_code==200
    with db.connect() as conn:stock=conn.execute("SELECT stock FROM products WHERE id='MENU-01'").fetchone()[0]
    assert c.post(path+'/cancel',headers={**student,'Idempotency-Key':'client-cancel-key'},json={'reason':'Solicita devolución'}).status_code==403
    h={**(admin if delivered else cashier),'Idempotency-Key':'cancel-valid-key'}
    assert c.post(path+'/cancel',headers=h,json={'reason':'   '}).status_code==422
    for _ in range(2):
        result=c.post(path+'/cancel',headers=h,json={'reason':'Solicita devolución'})
        assert result.status_code==200,result.text
        body=result.json()
        assert body['status']=='cancelled'
        assert body['cancellation']['refund_amount']==o['total']
        assert body['cancellation']['is_simulated'] is True
        assert body['cancellation']['previous_status']==('delivered' if delivered else 'ready')
    assert c.post(path+'/cancel',headers=h,json={'reason':'Motivo diferente'}).status_code==409
    assert c.post(path+'/cancel',headers={**admin,'Idempotency-Key':'second-cancel-key'},json={'reason':'Solicita devolución'}).status_code==409
    assert c.post(path+'/deliver',headers={**cashier,'Idempotency-Key':'late-delivery-key'},json=proof).status_code==409
    assert c.patch(path+'/status',headers=cashier,json={'status':'ready'}).status_code==409
    assert c.get('/api/v1/orders/'+o['id']+'/pickup-code',headers=student).status_code==409
    assert c.post('/api/v1/cashier/resolve-code',headers=cashier,json={'code':code}).status_code==409
    assert c.get('/api/v1/orders/'+o['id'],headers=student).json()['status']=='cancelled'
    assert not c.get('/api/v1/cashier/orders',headers=cashier).json()
    stats=c.get('/api/v1/admin/statistics?period=all',headers=admin).json()
    assert stats['total_collected']==stats['units_sold']==stats['active_count']==0
    assert stats['cancelled_count']==1 and stats['total_refunded']==o['total']
    assert stats['categories']==stats['top_products']==[]
    with db.connect() as conn:
        assert conn.execute('SELECT COUNT(*) FROM cancellations').fetchone()[0]==1
        assert conn.execute("SELECT stock FROM products WHERE id='MENU-01'").fetchone()[0]==stock
    assert any(e['kind']=='order.cancelled' for e in visible_events(db,{'id':'EST-01','role':'client'},0))
    assert all(e['order_id'] is None for e in visible_events(db,{'id':'EST-02','role':'client'},0))


def test_pending_cannot_cancel_or_scan_and_concurrent_refund(api):
    c,db=api
    student=auth(c);cashier=auth(c,'cristian@uct.cl','Cristian2026!')
    o=order(c,student).json();path='/api/v1/cashier/orders/'+o['id']
    code=c.get('/api/v1/orders/'+o['id']+'/pickup-code',headers=student).json()['code']
    assert c.post(path+'/cancel',headers={**cashier,'Idempotency-Key':'pending-cancel-key'},json={'reason':'Devolución'}).status_code==409
    assert c.post('/api/v1/cashier/pickup-verifications',headers=cashier,json={'code':code}).status_code==409
    for status in ('confirmed','ready'):c.patch(path+'/status',headers=cashier,json={'status':status}).raise_for_status()
    barrier=Barrier(2)
    def cancel(i):
        barrier.wait()
        return c.post(path+'/cancel',headers={**cashier,'Idempotency-Key':'parallel-cancel-'+str(i)},json={'reason':'Devolución'}).status_code
    with ThreadPoolExecutor(max_workers=2) as pool:statuses=list(pool.map(cancel,range(2)))
    assert sorted(statuses)==[200,409]
    with db.connect() as conn:assert conn.execute('SELECT COUNT(*) FROM cancellations').fetchone()[0]==1


def test_delivery_races_cancellation(api):
    c,db=api
    student=auth(c);cashier=auth(c,'cristian@uct.cl','Cristian2026!')
    o,code=ready_order(c,student,cashier);proof=verification(c,cashier,o['id'],code)
    path='/api/v1/cashier/orders/'+o['id'];barrier=Barrier(2)
    def action(name):
        barrier.wait()
        return c.post(path+'/'+name,headers={**cashier,'Idempotency-Key':'race-'+name+'-key'},json=proof if name=='deliver' else {'reason':'Devolución'}).status_code
    with ThreadPoolExecutor(max_workers=2) as pool:delivery,cancellation=list(pool.map(action,['deliver','cancel']))
    assert cancellation==200 and delivery in (200,409)
    assert c.get('/api/v1/orders/'+o['id'],headers=student).json()['status']=='cancelled'
    with db.connect() as conn:assert conn.execute('SELECT COUNT(*) FROM cancellations').fetchone()[0]==1


def test_migration_v2_keeps_orders_and_relations(tmp_path):
    import sqlite3
    from pathlib import Path
    from app.database import Database
    path=str(tmp_path/'legacy.db')
    with sqlite3.connect(path) as conn:
        conn.executescript((Path(__file__).parent/'fixtures/schema_v2.sql').read_text())
        conn.execute("INSERT INTO users VALUES('old-user','Usuario','old@example.test','hash','salt','client',1)")
        conn.execute("INSERT INTO products(id,name,category,price,stock) VALUES('old-product','Plato','Menú Normal',1000,4)")
        conn.execute("INSERT INTO orders VALUES('old-order','old-user',101,'2026-11-27',1000,'ready','old-qr','2026-11-27',NULL)")
        conn.execute("INSERT INTO order_items VALUES('old-order','old-product','Plato',1,1000)")
        conn.execute("INSERT INTO payments VALUES('old-order',1000,'simulated',1)")
        conn.execute("INSERT INTO orders VALUES('next-day','old-user',101,'2026-11-28',1000,'ready','second-qr','2026-11-28',NULL)")
        conn.execute("INSERT INTO payments VALUES('next-day',1000,'simulated',1)")
        conn.execute("INSERT INTO idempotency_keys VALUES('old-user','create','old-key','fingerprint','old-order')")
    db=Database(path)
    db.initialize();db.initialize()
    with db.connect(write=True) as conn:
        assert conn.execute('PRAGMA user_version').fetchone()[0]==6
        assert not conn.execute('PRAGMA foreign_key_check').fetchall()
        assert conn.execute("SELECT pickup_code FROM orders WHERE id='old-order'").fetchone()[0]=='old-qr'
        assert conn.execute('SELECT COUNT(*) FROM order_items').fetchone()[0]==1
        assert conn.execute('SELECT COUNT(*) FROM payments').fetchone()[0]==2
        tickets=conn.execute('SELECT serial,order_id FROM order_tickets ORDER BY serial')
        assert [tuple(row) for row in tickets]==[(1,'old-order'),(2,'next-day')]
        assert conn.execute('SELECT COUNT(*) FROM idempotency_keys').fetchone()[0]==1
        conn.execute("UPDATE orders SET status='cancelled' WHERE id='old-order'")
        with pytest.raises(sqlite3.IntegrityError):conn.execute("UPDATE orders SET user_id='missing' WHERE id='old-order'")


def test_order_note_visibility_validation_and_idempotency(api):
    c,db=api
    student=auth(c)
    cashier=auth(c,'cristian@uct.cl','Cristian2026!')
    other=auth(c,'estudiante2@uct.cl','Estudiante2026!')
    body={'items':[{'product_id':'MENU-01','quantity':1}], 'payment_method':'wallet',
          'note':'  Sin cebolla; salsa aparte. Café sin azúcar.  '}
    headers={**student,'Idempotency-Key':'note-order'}
    response=c.post('/api/v1/orders',headers=headers,json=body)
    assert response.status_code==201,response.text
    order=response.json()
    assert order['note']==body['note'].strip()
    assert c.post('/api/v1/orders',headers=headers,json=body).json()['id']==order['id']
    assert c.post('/api/v1/orders',headers=headers,json={**body,'note':'Con azúcar'}).status_code==409
    assert c.get('/api/v1/orders/'+order['id'],headers=other).status_code==404
    assert c.get('/api/v1/orders/'+order['id'],headers=cashier).json()['note']==order['note']
    assert next(o for o in c.get('/api/v1/cashier/orders',headers=cashier).json() if o['id']==order['id'])['note']==order['note']
    code=c.get('/api/v1/orders/'+order['id']+'/pickup-code',headers=student).json()['code']
    assert c.post('/api/v1/cashier/resolve-code',headers=cashier,json={'code':code}).json()['note']==order['note']
    for invalid in ['x'*501,None,42]:
        assert c.post('/api/v1/orders',headers={**student,'Idempotency-Key':'invalid-note'},json={**body,'note':invalid}).status_code==422


def test_order_note_default_and_limit(api):
    c,db=api
    student=auth(c)
    assert order(c,student).json()['note']==''
    body={'items':[{'product_id':'BEB-01','quantity':1}], 'payment_method':'wallet','note':'é'*500}
    # Use an existing inexpensive product; note validation must not affect checkout.
    product=min(c.get('/api/v1/products',headers=student).json(),key=lambda p:p['price'])
    body['items'][0]['product_id']=product['id']
    result=c.post('/api/v1/orders',headers={**student,'Idempotency-Key':'max-note'},json=body)
    assert result.status_code==201,result.text
    assert result.json()['note']=='é'*500


def test_order_codes_concurrent_payments_and_rollover(api):
    from app.services import format_order_code
    assert [format_order_code(n) for n in (999,1000,25974,25975)]==['A-999','B-001','Z-999','AA-001']
    c,db=api
    student=auth(c)
    barrier=Barrier(2)
    def checkout(key):
        barrier.wait()
        r=order(c,student,key=key)
        assert r.status_code==201,r.text
        return r.json()['order_code']
    with ThreadPoolExecutor(max_workers=2) as pool:
        assert sorted(pool.map(checkout,['paid-order-a','paid-order-b']))==['A-001','A-002']
    failed=order(c,student,key='out-of-money')
    assert failed.status_code==409
    with db.connect() as conn:
        assert conn.execute('SELECT COUNT(*) FROM order_tickets').fetchone()[0]==2


def test_absolute_stock_controls_availability_without_overwriting_sales(api):
    client, db = api
    admin = auth(client, 'admin@uct.cl', 'Admin2026!')
    student = auth(client)
    path = '/api/v1/admin/products/MENU-01'
    def stock():
        return next(p['stock'] for p in client.get('/api/v1/products', headers=student).json()
                    if p['id'] == 'MENU-01')
    assert client.patch(path, headers=student, json={'stock': 0}).status_code == 403
    for quantity in [0, 7, 7]:
        assert client.patch(path, headers=admin, json={'stock': quantity}).is_success
        assert stock() == quantity
        if quantity == 0:
            assert order(client, student).status_code == 409
    for invalid in [-1, 1.5, None]:
        assert client.patch(path, headers=admin, json={'stock': invalid}).status_code == 422
    assert order(client, student).status_code == 201
    assert client.patch(path, headers=admin, json={'description':'Nueva descripción'}).is_success
    assert stock() == 6


def test_register_institutional_account(api):
    c,_=api
    body={'name':'Alumno', 'email':' NUEVO@UCT.CL ', 'password':'Clave de prueba 42'}
    for email in ['abc@gmail.com','abc@uct.cl.ejemplo.com','@uct.cl','a@@uct.cl']:
        assert c.post('/api/v1/auth/register',json={**body,'email':email}).status_code==422
    assert c.post('/api/v1/auth/register',json={**body,'role':'admin'}).status_code==422
    response=c.post('/api/v1/auth/register',json=body)
    assert response.status_code==201,response.text
    assert response.json()['user']['role']=='client'
    assert response.json()['user']['email']=='nuevo@uct.cl'
    assert c.post('/api/v1/auth/register',json=body).status_code==409
    h=auth(c,'nuevo@uct.cl',body['password'])
    assert c.get('/api/v1/wallet',headers=h).json()['balance']==5000


def test_calendar_reports_cost_at_sale_and_pdf(api):
    c,db=api
    admin=auth(c,'admin@uct.cl','Admin2026!')
    student=auth(c)
    product='/api/v1/admin/products/MENU-01'
    assert c.patch(product,headers=admin,json={'unit_cost':1500}).is_success
    created=order(c,student).json()
    assert c.patch(product,headers=admin,json={'unit_cost':2200}).is_success
    with db.connect(write=True) as conn:
        conn.execute("UPDATE orders SET status='delivered', day='2026-12-01' WHERE id=?", (created['id'],))
    path='/api/v1/admin/statistics'
    for period,start,end in [('today','2026-12-01','2026-12-01'),('week','2026-11-30','2026-12-06'),('month','2026-12-01','2026-12-31')]:
        query=f'?period={period}&anchor=2026-12-01'
        stats=c.get(path+query,headers=admin).json()
        assert (stats['start_date'],stats['end_date'])==(start,end)
        assert stats['gross_profit']==created['total']-1500
        assert stats['top_products'][0]['id']=='MENU-01'
        assert stats['least_products'][0]['quantity']==0
        assert c.get(path+'.pdf'+query,headers=student).status_code==403
        pdf=c.get(path+'.pdf'+query,headers=admin)
        assert pdf.headers['content-type']=='application/pdf' and pdf.content.startswith(b'%PDF-')
    with db.connect(write=True) as conn:
        conn.execute("UPDATE order_items SET unit_cost=NULL WHERE order_id=?", (created['id'],))
    assert c.get(path+'?period=all',headers=admin).json()['gross_profit'] is None
    assert c.get(path+'?anchor=2026-11-01',headers=admin).json()['total_orders']==0
