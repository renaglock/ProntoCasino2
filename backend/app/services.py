import json
import secrets
import time
import uuid
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

from fastapi import HTTPException
from .security import digest, hash_password, verify
from . import wallet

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


def register(db, body):
    uid = str(uuid.uuid4())
    hashed, salt = hash_password(body.password)
    with db.connect(write=True) as conn:
        inserted = conn.execute(
            """INSERT INTO users(id,name,email,password_hash,salt,role) VALUES(?,?,?,?,?,'client')
               ON CONFLICT(email) DO NOTHING""",
            (uid, body.name, body.email, hashed, salt),
        ).rowcount
        if not inserted:
            raise HTTPException(409, 'Este correo ya tiene una cuenta. Inicia sesión.')
        wallet.ensure(conn, uid)
        result = tokens(conn, uid)
    return {**result, 'user': {'id': uid, 'email': body.email, 'name': body.name, 'role': 'client'}}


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


def format_order_code(serial):
    """999 numbers per letter group; Z-999 is followed by AA-001."""
    group, number = divmod(serial - 1, 999)
    letters = ""
    group += 1
    while group:
        group, remainder = divmod(group - 1, 26)
        letters = chr(ord("A") + remainder) + letters
    return f"{letters}-{number + 1:03d}"


def read_order(conn, oid, user):
    row = conn.execute('SELECT o.*,u.name AS customer_name,t.serial FROM orders o JOIN users u ON u.id=o.user_id JOIN order_tickets t ON t.order_id=o.id WHERE o.id=?',(oid,)).fetchone()
    if not row or (row['user_id'] != user['id'] and user['role'] not in STAFF):
        raise HTTPException(404, 'Pedido no encontrado')
    result = dict(row)
    result['order_code'] = format_order_code(result.pop('serial'))
    result.pop('pickup_code')
    result['items'] = [dict(i) for i in conn.execute('SELECT product_id,name,quantity,unit_price FROM order_items WHERE order_id=?',(oid,))]
    result['payment'] = dict(conn.execute('SELECT method,is_simulated,amount,source,card_id,source_label FROM payments WHERE order_id=?',(oid,)).fetchone())
    result['payment']['is_simulated'] = True
    cancellation=conn.execute('''SELECT c.reason,c.previous_status,c.refund_amount,c.created_at,
        u.name AS actor_name FROM cancellations c JOIN users u ON u.id=c.actor_id WHERE c.order_id=?''',(oid,)).fetchone()
    result['cancellation'] = {**dict(cancellation),'is_simulated':True} if cancellation else None
    return result


def existing(conn, uid, scope, key, fingerprint):
    row = conn.execute('SELECT * FROM idempotency_keys WHERE user_id=? AND scope=? AND key=?',(uid,scope,key)).fetchone()
    if row and row['fingerprint'] != fingerprint:
        raise HTTPException(409, 'La clave de reintento ya fue utilizada con otros datos')
    return row['order_id'] if row else None


def create_order(db, user, body, key):
    require_role(user, ('client','guest'))
    # Preserve retry compatibility with orders created before notes existed.
    payload=body.model_dump()
    if not payload['note']:payload.pop('note')
    fingerprint = digest(json.dumps(payload,sort_keys=True))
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
        conn.execute('''INSERT INTO orders(id,user_id,comanda,day,total,status,pickup_code,created_at,note)
                        VALUES(?,?,?,?,?,?,?,?,?)''',
                     (oid,user['id'],comanda,day,total,'pending','pc1_'+secrets.token_urlsafe(32),now(),body.note))
        for p, quantity, price in items:
            conn.execute('INSERT INTO order_items(order_id,product_id,name,quantity,unit_price,unit_cost) VALUES(?,?,?,?,?,?)',
                         (oid,p['id'],p['name'],quantity,price,p['unit_cost']))
        wallet.charge(conn,user['id'],oid,total,body.payment_method,body.card_id)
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


def verify_pickup(db,user,body):
    require_role(user,STAFF)
    with db.connect(write=True) as conn:
        row=conn.execute('SELECT id,status FROM orders WHERE pickup_code=?',(body.code,)).fetchone()
        if not row:
            raise HTTPException(404,'Código QR no válido')
        if body.order_id and row['id']!=body.order_id:
            raise HTTPException(409,'Este QR pertenece a otra comanda. Escanea el QR del pedido abierto.')
        if row['status']!='ready':
            raise HTTPException(409,'El pedido debe estar listo para retirar y no estar entregado ni anulado.')
        token=secrets.token_urlsafe(32)
        expires=time.time()+120
        conn.execute('DELETE FROM pickup_verifications WHERE expires_at<? AND used_at IS NULL',(time.time(),))
        conn.execute('INSERT INTO pickup_verifications VALUES(?,?,?,?,?,NULL)',
                     (digest(token),row['id'],user['id'],user['session_id'],expires))
        return {'order':read_order(conn,row['id'],user),'verification_token':token,'expires_at':expires}


def deliver(db,user,oid,body,key):
    require_role(user,STAFF)
    fingerprint=digest(oid+':'+body.verification_token)
    with db.connect(write=True) as conn:
        old=existing(conn,user['id'],'deliver',key,fingerprint)
        if old:
            return read_order(conn,old,user)
        order=read_order(conn,oid,user)
        if order['status'] != 'ready':
            raise HTTPException(409,'Solo se puede entregar un pedido listo; puede que ya se haya entregado o anulado.')
        verification=conn.execute('''SELECT * FROM pickup_verifications WHERE token_hash=? AND order_id=?
            AND actor_id=? AND session_id=? AND used_at IS NULL AND expires_at>?''',
            (digest(body.verification_token),oid,user['id'],user['session_id'],time.time())).fetchone()
        if not verification:
            raise HTTPException(409,'Escanea nuevamente el QR del estudiante para confirmar la entrega.')
        timestamp=now()
        conn.execute('UPDATE pickup_verifications SET used_at=? WHERE token_hash=?',(timestamp,verification['token_hash']))
        conn.execute('UPDATE orders SET status=?,delivered_at=? WHERE id=?',('delivered',timestamp,oid))
        conn.execute('INSERT INTO idempotency_keys VALUES(?,?,?,?,?)',(user['id'],'deliver',key,fingerprint,oid))
        event(conn,'order.delivered',order['user_id'],oid)
        return read_order(conn,oid,user)


def cancel_order(db,user,oid,body,key):
    require_role(user,STAFF)
    fingerprint=digest(oid+':'+body.reason)
    with db.connect(write=True) as conn:
        old=existing(conn,user['id'],'cancel',key,fingerprint)
        if old:
            return read_order(conn,old,user)
        order=read_order(conn,oid,user)
        if order['status'] not in ('ready','delivered'):
            raise HTTPException(409,'Solo se pueden anular pedidos listos para retirar o entregados.')
        conn.execute('INSERT INTO cancellations VALUES(?,?,?,?,?,1,?)',
                     (oid,user['id'],body.reason,order['status'],order['payment']['amount'],now()))
        wallet.refund(conn,order['user_id'],oid,order['payment'])
        conn.execute("UPDATE orders SET status='cancelled' WHERE id=?",(oid,))
        conn.execute('DELETE FROM pickup_verifications WHERE order_id=? AND used_at IS NULL',(oid,))
        conn.execute('INSERT INTO idempotency_keys VALUES(?,?,?,?,?)',(user['id'],'cancel',key,fingerprint,oid))
        # Prepared/returned food is not automatically put back on sale.
        event(conn,'order.cancelled',order['user_id'],oid)
        return read_order(conn,oid,user)


def visible_events(db,user,after):
    with db.connect() as conn:
        return [dict(r) for r in conn.execute('''SELECT id,order_id,kind FROM order_events
            WHERE id>? AND (user_id IS NULL OR user_id=? OR ?=1) ORDER BY id LIMIT 100''',
            (after,user['id'],int(user['role'] in STAFF)))]
