from concurrent.futures import ThreadPoolExecutor
from threading import Barrier

import pytest
from test_api import api, auth, verification


def wallet(c,h):
    r=c.get('/api/v1/wallet',headers=h)
    assert r.status_code==200,r.text
    return r.json()


def buy(c,h,source='wallet',card=None,key='wallet-buy-key',pid='MENU-01',qty=1):
    body={'items':[{'product_id':pid,'quantity':qty}],'payment_method':source}
    if card:body['card_id']=card
    return c.post('/api/v1/orders',headers={**h,'Idempotency-Key':key},json=body)


def topup(c,h,card,amount,key='wallet-topup-key'):
    return c.post('/api/v1/wallet/top-ups',headers={**h,'Idempotency-Key':key},json={'card_id':card,'amount':amount})


def stock(db):
    with db.connect() as conn:return conn.execute("SELECT stock FROM products WHERE id='MENU-01'").fetchone()[0]


def test_wallet_initial_balance_once_and_card_management(api):
    c,db=api;h=auth(c)
    first=wallet(c,h)
    assert first['balance']==5000 and first['cards'][0]['balance']==10000 and first['is_simulated']
    assert len(first['movements'])==2
    cid=first['cards'][0]['id']
    assert topup(c,h,cid,3000).status_code==201
    assert c.delete('/api/v1/wallet/cards/'+cid,headers=h).status_code==200
    db.initialize(demo=True)
    second=wallet(c,auth(c))
    assert second['balance']==8000 and second['cards'][0]['balance']==7000
    assert len(second['cards'])==1 and second['cards'][0]['active'] is False
    assert len(second['movements'])==4
    headers={**h,'Idempotency-Key':'new-card-stable-key'}
    r=c.post('/api/v1/wallet/cards',headers=headers,json={'name':'Mi segunda tarjeta'})
    assert r.status_code==201
    assert c.post('/api/v1/wallet/cards',headers=headers,json={'name':'Mi segunda tarjeta'}).json()['card_id']==r.json()['card_id']
    assert c.post('/api/v1/wallet/cards',headers=headers,json={'name':'Otra tarjeta'}).status_code==409
    fresh=wallet(c,h)
    assert len(fresh['cards'])==2 and fresh['cards'][1]['balance']==10000
    # API deliberately accepts no real PAN or CVV.
    assert c.post('/api/v1/wallet/cards',headers=headers,json={'name':'Real','number':'4111111111111111','cvv':'123'}).status_code==422


def test_wallet_ownership_roles_and_validation(api):
    c,db=api;h=auth(c);other=auth(c,'estudiante2@uct.cl','Estudiante2026!');admin=auth(c,'admin@uct.cl','Admin2026!')
    cid=wallet(c,h)['cards'][0]['id'];before=stock(db)
    assert c.get('/api/v1/wallet').status_code==401
    assert c.get('/api/v1/wallet',headers=admin).status_code==403
    assert c.delete('/api/v1/wallet/cards/'+cid,headers=other).status_code==404
    assert topup(c,other,cid,1000).status_code==404
    assert buy(c,other,'card',cid).status_code==404
    assert stock(db)==before
    for amount in (0,-1,True,1.5,'1000',1000001):assert topup(c,h,cid,amount).status_code==422
    assert buy(c,h,'card').status_code==422
    assert buy(c,h,'wallet',cid).status_code==422
    assert buy(c,h,'simulated').status_code==422
    assert wallet(c,h)['cards'][0]['balance']==10000


def test_recharge_conserves_balances_and_retries(api):
    c,db=api;h=auth(c);cid=wallet(c,h)['cards'][0]['id']
    first=topup(c,h,cid,3000)
    assert first.status_code==201
    assert topup(c,h,cid,3000).json()['transfer_id']==first.json()['transfer_id']
    assert topup(c,h,cid,4000).status_code==409
    current=wallet(c,h)
    assert current['balance']==8000 and current['cards'][0]['balance']==7000
    assert sum(m['amount'] for m in current['movements'] if m['kind']=='top_up')==0
    assert topup(c,h,cid,7001,'too-much-topup').status_code==409
    assert wallet(c,h)==current
    assert topup(c,h,cid,7000,'drain-card-topup').status_code==201
    drained=wallet(c,h)
    assert drained['balance']==15000 and drained['cards'][0]['balance']==0
    assert topup(c,h,cid,1,'empty-card-topup').status_code==409


@pytest.mark.parametrize('source',['wallet','card'])
def test_purchase_debit_and_insufficient_funds_are_atomic(api,source):
    c,db=api;h=auth(c);w=wallet(c,h);cid=w['cards'][0]['id'] if source=='card' else None
    first=buy(c,h,source,cid)
    assert first.status_code==201,first.text
    assert first.json()['payment']['source']==source
    assert first.json()['payment']['amount']==4800
    assert buy(c,h,source,cid).json()['id']==first.json()['id']
    current=wallet(c,h)
    assert current['balance']==(200 if source=='wallet' else 5000)
    assert current['cards'][0]['balance']==(5200 if source=='card' else 10000)
    before_stock=stock(db)
    # 2 x 4,800 exceeds either remaining source, but stock is sufficient.
    failed=buy(c,h,source,cid,key='insufficient-buy',qty=2)
    assert failed.status_code==409 and 'Saldo insuficiente' in failed.text
    assert stock(db)==before_stock and wallet(c,h)==current
    with db.connect() as conn:
        assert conn.execute('SELECT COUNT(*) FROM orders').fetchone()[0]==1
        assert conn.execute('SELECT COUNT(*) FROM payments').fetchone()[0]==1
        assert conn.execute("SELECT COUNT(*) FROM wallet_movements WHERE kind='purchase'").fetchone()[0]==1


def test_card_exactly_empty_and_inactive_card_cannot_pay(api):
    c,db=api;h=auth(c);cid=wallet(c,h)['cards'][0]['id']
    assert topup(c,h,cid,400).status_code==201
    assert buy(c,h,'card',cid,qty=2).status_code==201
    assert wallet(c,h)['cards'][0]['balance']==0
    assert buy(c,h,'card',cid,key='no-funds-buy').status_code==409
    assert c.delete('/api/v1/wallet/cards/'+cid,headers=h).status_code==200
    assert buy(c,h,'card',cid,key='archived-card-buy').status_code==404
    assert topup(c,h,cid,1,'archived-topup').status_code==404


@pytest.mark.parametrize('source',['wallet','card'])
@pytest.mark.parametrize('delivered',[False,True])
def test_refund_original_source_once_including_archived_card(api,source,delivered):
    c,db=api;h=auth(c);cashier=auth(c,'cristian@uct.cl','Cristian2026!');initial=wallet(c,h)
    cid=initial['cards'][0]['id'] if source=='card' else None
    o=buy(c,h,source,cid).json();path='/api/v1/cashier/orders/'+o['id']
    for status in ('confirmed','ready'):c.patch(path+'/status',headers=cashier,json={'status':status}).raise_for_status()
    if delivered:
        code=c.get('/api/v1/orders/'+o['id']+'/pickup-code',headers=h).json()['code']
        proof=verification(c,cashier,o['id'],code)
        c.post(path+'/deliver',headers={**cashier,'Idempotency-Key':'refund-delivery-key'},json=proof).raise_for_status()
    if cid:c.delete('/api/v1/wallet/cards/'+cid,headers=h).raise_for_status()
    for _ in range(2):
        result=c.post(path+'/cancel',headers={**cashier,'Idempotency-Key':'refund-cancel-key'},json={'reason':'Devolución de prueba'})
        assert result.status_code==200,result.text
    after=wallet(c,h)
    assert after['balance']==5000 and after['cards'][0]['balance']==10000
    assert len([m for m in after['movements'] if m['kind']=='refund'])==1
    assert after['cards'][0]['active']==(source!='card')
    assert result.json()['payment']['source_label']==o['payment']['source_label']


def test_legacy_order_cancellation_does_not_create_balance(api):
    c,db=api;h=auth(c);cashier=auth(c,'cristian@uct.cl','Cristian2026!');before=wallet(c,h)
    with db.connect(write=True) as conn:
        conn.execute("INSERT INTO orders(id,user_id,comanda,day,total,status,pickup_code,created_at,delivered_at) VALUES('old-order','EST-01',1,'2026-11-01',9000,'ready','legacy-code','2026-11-01',NULL)")
        conn.execute("INSERT INTO payments(order_id,amount,method,is_simulated) VALUES('old-order',9000,'simulated',1)")
    r=c.post('/api/v1/cashier/orders/old-order/cancel',headers={**cashier,'Idempotency-Key':'legacy-refund-key'},json={'reason':'Anulación histórica'})
    assert r.status_code==200
    assert wallet(c,h)==before


def test_purchase_and_recharge_cannot_overspend_concurrently(api):
    c,db=api;h=auth(c);admin=auth(c,'admin@uct.cl','Admin2026!');cid=wallet(c,h)['cards'][0]['id']
    pid=c.post('/api/v1/admin/products',headers=admin,json={'name':'Prueba concurrencia','category':'Menú Normal','price':6000,'stock':2}).json()['id']
    barrier=Barrier(2)
    def operation(name):
        barrier.wait()
        return (buy(c,h,'card',cid,pid=pid) if name=='buy' else topup(c,h,cid,6000)).status_code
    with ThreadPoolExecutor(max_workers=2) as pool:purchase,recharge=list(pool.map(operation,['buy','topup']))
    assert sorted([purchase,recharge])==[201,409]
    after=wallet(c,h)
    assert after['cards'][0]['balance']==4000
    assert after['balance']==(11000 if recharge==201 else 5000)
    with db.connect() as conn:
        assert conn.execute('SELECT stock FROM products WHERE id=?',(pid,)).fetchone()[0]==(1 if purchase==201 else 2)


def test_concurrent_same_topup_key_charges_once(api):
    c,db=api;h=auth(c);cid=wallet(c,h)['cards'][0]['id'];barrier=Barrier(2)
    def operation(_):
        barrier.wait();result=topup(c,h,cid,3000);assert result.status_code==201;return result.json()['transfer_id']
    with ThreadPoolExecutor(max_workers=2) as pool:ids=list(pool.map(operation,range(2)))
    assert ids[0]==ids[1]
    after=wallet(c,h)
    assert after['balance']==8000 and after['cards'][0]['balance']==7000
    with db.connect() as conn:assert conn.execute('SELECT COUNT(*) FROM wallet_transfers').fetchone()[0]==1
