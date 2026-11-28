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
        'items':items or [{'product_id':'MENU-01','quantity':1}], 'payment_method':'simulated'})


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
    assert order(c,student).json()['id']==oid
    assert c.get(f'/api/v1/orders/{oid}',headers=other).status_code==404
    assert c.get('/api/v1/cashier/orders',headers=student).status_code==403
    assert c.post('/api/v1/admin/products/MENU-01/stock-adjustments',headers=cashier,json={'delta':1}).status_code==403
    code=c.get(f'/api/v1/orders/{oid}/pickup-code',headers=student).json()['code']
    assert c.post('/api/v1/cashier/resolve-code',headers=cashier,json={'code':code}).json()['id']==oid
    delivery={**cashier,'Idempotency-Key':'delivery-key-1'}
    assert c.post(f'/api/v1/cashier/orders/{oid}/deliver',headers=delivery).status_code==409
    for status in ('confirmed','ready'):
        assert c.patch(f'/api/v1/cashier/orders/{oid}/status',headers=cashier,json={'status':status}).status_code==200
    for _ in range(2):
        assert c.post(f'/api/v1/cashier/orders/{oid}/deliver',headers=delivery).json()['status']=='delivered'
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
