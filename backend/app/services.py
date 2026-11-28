import json
import secrets
import time
import uuid
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

from fastapi import HTTPException
from .security import digest, hash_password, verify

STAFF = ('cashier', 'admin')


def now():
    return datetime.now(timezone.utc).isoformat()


def require_role(user, roles):
    if user['role'] not in roles:
        raise HTTPException(403, 'No tienes permiso para esta acción')


def public_user(row):
    return {k: row[k] for k in ('id','name','email','role')}


def tokens(conn, uid, session_id=None):
    access, refresh = secrets.token_urlsafe(32), secrets.token_urlsafe(48)
    sid = session_id or str(uuid.uuid4())
    conn.execute('INSERT OR REPLACE INTO sessions VALUES(?,?,?,?,?,?)',
                 (sid,uid,digest(access),digest(refresh),time.time()+1800,time.time()+604800))
    return dict(access_token=access, refresh_token=refresh, expires_in=1800, token_type='bearer')


# Equal-cost verification for unknown accounts.
DUMMY_HASH, DUMMY_SALT = hash_password(secrets.token_hex(32))


def login(db, body):
    with db.connect() as conn:
        row = conn.execute('SELECT * FROM users WHERE email=?', (body.email.lower(),)).fetchone()
    valid = verify(body.password, row['password_hash'] if row else DUMMY_HASH,
                   row['salt'] if row else DUMMY_SALT)
    if not row or not valid or not row['active']:
        raise HTTPException(401, 'Correo o contraseña incorrectos')
    with db.connect(write=True) as conn:
        result = tokens(conn, row['id'])
    return {**result, 'user': public_user(row)}


def authenticate(db, token):
    with db.connect() as conn:
        row = conn.execute('''SELECT u.*,s.id AS session_id FROM users u JOIN sessions s ON s.user_id=u.id
                              WHERE s.access_hash=? AND s.access_expires>? AND u.active=1''',
                           (digest(token),time.time())).fetchone()
    if not row:
        raise HTTPException(401, 'La sesión ha caducado')
    return dict(row)


def event(conn, kind, uid=None, oid=None):
    conn.execute('INSERT INTO order_events(user_id,order_id,kind,created_at) VALUES(?,?,?,?)',
                 (uid,oid,kind,now()))


def read_order(conn, oid, user):
    row = conn.execute('SELECT o.*,u.name AS customer_name FROM orders o JOIN users u ON u.id=o.user_id WHERE o.id=?',(oid,)).fetchone()
    if not row or (row['user_id'] != user['id'] and user['role'] not in STAFF):
        raise HTTPException(404, 'Pedido no encontrado')
    result = dict(row)
    result.pop('pickup_code')
    result['items'] = [dict(i) for i in conn.execute('SELECT product_id,name,quantity,unit_price FROM order_items WHERE order_id=?',(oid,))]
    result['payment'] = dict(conn.execute('SELECT method,is_simulated,amount FROM payments WHERE order_id=?',(oid,)).fetchone())
    result['payment']['is_simulated'] = True
    return result


def existing(conn, uid, scope, key, fingerprint):
    row = conn.execute('SELECT * FROM idempotency_keys WHERE user_id=? AND scope=? AND key=?',(uid,scope,key)).fetchone()
    if row and row['fingerprint'] != fingerprint:
        raise HTTPException(409, 'La clave de reintento ya fue utilizada con otros datos')
    return row['order_id'] if row else None


def create_order(db, user, body, key):
    require_role(user, ('client','guest'))
    fingerprint = digest(json.dumps(body.model_dump(),sort_keys=True))
    with db.connect(write=True) as conn:
        previous = existing(conn,user['id'],'create',key,fingerprint)
        if previous:
            return read_order(conn,previous,user)
        items, total = [], 0
        for item in body.items:
            p = conn.execute('SELECT * FROM products WHERE id=? AND active=1',(item.product_id,)).fetchone()
            if not p or conn.execute('UPDATE products SET stock=stock-? WHERE id=? AND active=1 AND stock>=?',
                                     (item.quantity,item.product_id,item.quantity)).rowcount != 1:
                raise HTTPException(409, 'Stock insuficiente; actualiza tu carrito')
            price=p['offer_price'] if p['offer_price'] is not None else p['price']
            items.append((p,item.quantity,price))
            total += price*item.quantity
        day = datetime.now(ZoneInfo('America/Santiago')).date().isoformat()
        conn.execute('INSERT INTO daily_sequences(day,value) VALUES(?,100) ON CONFLICT(day) DO NOTHING',(day,))
        comanda = conn.execute('UPDATE daily_sequences SET value=value+1 WHERE day=? RETURNING value',(day,)).fetchone()[0]
        oid = str(uuid.uuid4())
        conn.execute('INSERT INTO orders VALUES(?,?,?,?,?,?,?,?,NULL)',
                     (oid,user['id'],comanda,day,total,'pending','pc1_'+secrets.token_urlsafe(32),now()))
        for p, quantity, price in items:
            conn.execute('INSERT INTO order_items VALUES(?,?,?,?,?)',(oid,p['id'],p['name'],quantity,price))
        conn.execute('INSERT INTO payments VALUES(?,?,?,1)',(oid,total,'simulated'))
        conn.execute('INSERT INTO idempotency_keys VALUES(?,?,?,?,?)',(user['id'],'create',key,fingerprint,oid))
        event(conn,'order.created',user['id'],oid)
        event(conn,'catalog.updated')
        return read_order(conn,oid,user)


def update_status(db, user, oid, status):
    require_role(user,STAFF)
    with db.connect(write=True) as conn:
        order=read_order(conn,oid,user)
        previous={'confirmed':'pending','ready':'confirmed'}[status]
        if order['status'] == status:
            return order
        if order['status'] != previous:
            raise HTTPException(409,'Transición de estado no permitida')
        conn.execute('UPDATE orders SET status=? WHERE id=?',(status,oid))
        event(conn,'order.updated',order['user_id'],oid)
        return read_order(conn,oid,user)


def deliver(db,user,oid,key):
    require_role(user,STAFF)
    with db.connect(write=True) as conn:
        old=existing(conn,user['id'],'deliver',key,oid)
        if old:
            return read_order(conn,old,user)
        order=read_order(conn,oid,user)
        if order['status'] != 'ready':
            raise HTTPException(409,'Solo se puede entregar un pedido listo; puede que ya se haya entregado')
        conn.execute('UPDATE orders SET status=?,delivered_at=? WHERE id=?',('delivered',now(),oid))
        conn.execute('INSERT INTO idempotency_keys VALUES(?,?,?,?,?)',(user['id'],'deliver',key,oid,oid))
        event(conn,'order.delivered',order['user_id'],oid)
        return read_order(conn,oid,user)


def visible_events(db,user,after):
    with db.connect() as conn:
        return [dict(r) for r in conn.execute('''SELECT id,order_id,kind FROM order_events
            WHERE id>? AND (user_id IS NULL OR user_id=? OR ?=1) ORDER BY id LIMIT 100''',
            (after,user['id'],int(user['role'] in STAFF)))]
