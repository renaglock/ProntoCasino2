"""Fictional balances only. All mutations run in the caller's SQLite transaction."""
import json
import secrets
import uuid
from datetime import datetime, timezone

from fastapi import HTTPException
from .security import digest


def now():
    return datetime.now(timezone.utc).isoformat()


def changed(conn, uid):
    conn.execute('INSERT INTO order_events(user_id,kind,created_at) VALUES(?,?,?)',
                 (uid,'wallet.updated',now()))


def movement(conn,uid,card_id,kind,amount,balance,description,oid=None,transfer_id=None):
    conn.execute('INSERT INTO wallet_movements VALUES(?,?,?,?,?,?,?,?,?,?,?)',
                 (str(uuid.uuid4()),uid,card_id,kind,amount,balance,description,oid,transfer_id,now(),1))


def new_card(conn,uid,name):
    cid=str(uuid.uuid4())
    last4=f'{secrets.randbelow(10000):04d}'
    conn.execute('INSERT INTO demo_cards VALUES(?,?,?,?,10000,1,?)',(cid,uid,name,last4,now()))
    movement(conn,uid,cid,'initial',10000,10000,'Saldo inicial de tarjeta demo')
    return cid


def ensure(conn,uid):
    if conn.execute('INSERT OR IGNORE INTO wallets VALUES(?,5000,?)',(uid,now())).rowcount:
        movement(conn,uid,None,'initial',5000,5000,'Saldo de bienvenida demo')
        new_card(conn,uid,'Mi tarjeta demo')
        changed(conn,uid)


def snapshot(conn,uid):
    balance=conn.execute('SELECT balance FROM wallets WHERE user_id=?',(uid,)).fetchone()[0]
    cards=[{**dict(r),'active':bool(r['active'])} for r in conn.execute(
        'SELECT id,name,last4,balance,active FROM demo_cards WHERE user_id=? ORDER BY created_at,id',(uid,))]
    history=[dict(r) for r in conn.execute('''SELECT m.id,m.card_id,m.kind,m.amount,m.balance_after,
        m.description,m.order_id,m.transfer_id,m.created_at,
        CASE WHEN m.card_id IS NULL THEN 'Saldo de la cuenta' ELSE c.name || ' •••• ' || c.last4 END AS source_label
        FROM wallet_movements m LEFT JOIN demo_cards c ON c.id=m.card_id
        WHERE m.user_id=? ORDER BY m.created_at DESC,m.rowid DESC LIMIT 100''',(uid,))]
    return {'balance':balance,'cards':cards,'movements':history,'is_simulated':True}


def read(db,uid):
    with db.connect(write=True) as conn:
        ensure(conn,uid)
        return snapshot(conn,uid)


def previous(conn,uid,scope,key,fingerprint):
    row=conn.execute('SELECT fingerprint,result_id FROM wallet_operations WHERE user_id=? AND scope=? AND key=?',
                     (uid,scope,key)).fetchone()
    if row and row['fingerprint']!=fingerprint:
        raise HTTPException(409,'La clave de reintento ya fue utilizada con otros datos.')
    return row['result_id'] if row else None


def add_card(db,uid,body,key):
    fingerprint=digest(body.name)
    with db.connect(write=True) as conn:
        ensure(conn,uid)
        cid=previous(conn,uid,'card',key,fingerprint)
        if not cid:
            cid=new_card(conn,uid,body.name)
            conn.execute('INSERT INTO wallet_operations VALUES(?,?,?,?,?)',(uid,'card',key,fingerprint,cid))
            changed(conn,uid)
        return {'card_id':cid,'wallet':snapshot(conn,uid)}


def remove_card(db,uid,cid):
    with db.connect(write=True) as conn:
        card=conn.execute('SELECT * FROM demo_cards WHERE id=? AND user_id=?',(cid,uid)).fetchone()
        if not card:
            raise HTTPException(404,'Tarjeta no encontrada.')
        if card['active']:
            conn.execute('UPDATE demo_cards SET active=0 WHERE id=?',(cid,))
            changed(conn,uid)
        return {'ok':True,'wallet':snapshot(conn,uid)}


def top_up(db,uid,body,key):
    fingerprint=digest(json.dumps(body.model_dump(),sort_keys=True))
    with db.connect(write=True) as conn:
        ensure(conn,uid)
        tid=previous(conn,uid,'topup',key,fingerprint)
        if tid:
            return {'transfer_id':tid,'wallet':snapshot(conn,uid)}
        card=conn.execute('SELECT * FROM demo_cards WHERE id=? AND user_id=? AND active=1',(body.card_id,uid)).fetchone()
        if not card:
            raise HTTPException(404,'Selecciona una tarjeta demo activa de tu cuenta.')
        if conn.execute('UPDATE demo_cards SET balance=balance-? WHERE id=? AND balance>=?',
                        (body.amount,card['id'],body.amount)).rowcount!=1:
            raise HTTPException(409,'Saldo insuficiente en la tarjeta. La recarga no se realizó.')
        conn.execute('UPDATE wallets SET balance=balance+? WHERE user_id=?',(body.amount,uid))
        balance=conn.execute('SELECT balance FROM wallets WHERE user_id=?',(uid,)).fetchone()[0]
        tid=str(uuid.uuid4())
        conn.execute('INSERT INTO wallet_transfers VALUES(?,?,?,?,?)',(tid,uid,card['id'],body.amount,now()))
        movement(conn,uid,card['id'],'top_up',-body.amount,card['balance']-body.amount,'Recarga a la cuenta',transfer_id=tid)
        movement(conn,uid,None,'top_up',body.amount,balance,'Recarga desde '+card['name'],transfer_id=tid)
        conn.execute('INSERT INTO wallet_operations VALUES(?,?,?,?,?)',(uid,'topup',key,fingerprint,tid))
        changed(conn,uid)
        return {'transfer_id':tid,'wallet':snapshot(conn,uid)}


def charge(conn,uid,oid,amount,method,card_id):
    ensure(conn,uid)
    if method=='wallet':
        if conn.execute('UPDATE wallets SET balance=balance-? WHERE user_id=? AND balance>=?',(amount,uid,amount)).rowcount!=1:
            raise HTTPException(409,'Saldo insuficiente en tu cuenta. Añade saldo o elige una tarjeta.')
        balance=conn.execute('SELECT balance FROM wallets WHERE user_id=?',(uid,)).fetchone()[0]
        label='Saldo de la cuenta'
    else:
        card=conn.execute('SELECT * FROM demo_cards WHERE id=? AND user_id=? AND active=1',(card_id,uid)).fetchone()
        if not card:
            raise HTTPException(404,'Selecciona una tarjeta demo activa de tu cuenta.')
        if conn.execute('UPDATE demo_cards SET balance=balance-? WHERE id=? AND balance>=?',(amount,card_id,amount)).rowcount!=1:
            raise HTTPException(409,'Saldo insuficiente en la tarjeta. Elige otro medio de pago.')
        balance=card['balance']-amount
        label=card['name']+' •••• '+card['last4']
    conn.execute('''INSERT INTO payments(order_id,amount,method,is_simulated,source,card_id,source_label)
        VALUES(?,?,'simulated',1,?,?,?)''',(oid,amount,method,card_id,label))
    movement(conn,uid,card_id,'purchase',-amount,balance,'Compra de comanda',oid=oid)
    changed(conn,uid)


def refund(conn,uid,oid,payment):
    # Legacy orders never debited an account; do not mint funds when cancelling them.
    if payment['source']=='legacy':
        return
    amount=payment['amount']
    cid=payment['card_id']
    if payment['source']=='wallet':
        conn.execute('UPDATE wallets SET balance=balance+? WHERE user_id=?',(amount,uid))
        balance=conn.execute('SELECT balance FROM wallets WHERE user_id=?',(uid,)).fetchone()[0]
    else:
        # Archived cards remain valid destinations for refunds, never for purchases.
        conn.execute('UPDATE demo_cards SET balance=balance+? WHERE id=? AND user_id=?',(amount,cid,uid))
        balance=conn.execute('SELECT balance FROM demo_cards WHERE id=? AND user_id=?',(cid,uid)).fetchone()[0]
    movement(conn,uid,cid,'refund',amount,balance,'Devolución por anulación',oid=oid)
    changed(conn,uid)
