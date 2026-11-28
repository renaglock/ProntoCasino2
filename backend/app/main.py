import asyncio
import json
import os
import sqlite3
import time
import uuid
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Annotated

from fastapi import Depends, FastAPI, Header, HTTPException, Request
from fastapi.responses import JSONResponse, StreamingResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from starlette.concurrency import run_in_threadpool

from .database import Database
from .schemas import Login, Refresh, CreateOrder, Resolve, Status, ProductInput, ProductEdit, Stock
from .security import digest
from . import services as svc


def create_app(db_path=None,demo=None):
    db=Database(db_path or os.getenv('PRONTO_DB',str(Path(__file__).parents[1]/'var'/'pronto.sqlite3')))
    demo = os.getenv('PRONTO_DEMO','0')=='1' if demo is None else demo

    @asynccontextmanager
    async def lifespan(app):
        await run_in_threadpool(db.initialize,demo)
        yield

    app=FastAPI(title='Pronto Casino — MVP',version='1.0.0',lifespan=lifespan)
    app.state.db=db
    bearer=HTTPBearer(auto_error=False)

    def user(credentials: Annotated[HTTPAuthorizationCredentials | None,Depends(bearer)]):
        if not credentials or credentials.scheme.lower()!='bearer':
            raise HTTPException(401,'Inicia sesión')
        return svc.authenticate(db,credentials.credentials)

    def idempotency(idempotency_key: Annotated[str,Header(min_length=8,max_length=128)]):
        return idempotency_key

    @app.exception_handler(sqlite3.OperationalError)
    async def database_error(request,exc):
        if 'locked' in str(exc).lower():
            return JSONResponse(status_code=503,content={'detail':'Servidor ocupado; reintenta con la misma clave'},headers={'Retry-After':'1'})
        raise exc

    @app.middleware('http')
    async def no_cache(request,call_next):
        response=await call_next(request)
        response.headers['Cache-Control']='no-store'
        response.headers['X-Content-Type-Options']='nosniff'
        return response

    @app.get('/health')
    def health():
        with db.connect() as c: c.execute('SELECT 1')
        return {'status':'ok','payments':'simulated'}

    @app.post('/api/v1/auth/login')
    def login(body:Login): return svc.login(db,body)

    @app.post('/api/v1/auth/guest')
    def guest():
        uid='guest-'+uuid.uuid4().hex
        with db.connect(write=True) as c:
            c.execute('INSERT INTO users(id,name,email,password_hash,salt,role) VALUES(?,?,?,?,?,?)',
                      (uid,'Invitado',uid+'@demo.invalid',svc.DUMMY_HASH,svc.DUMMY_SALT,'guest'))
            result=svc.tokens(c,uid)
            return {**result,'user':{'id':uid,'name':'Invitado','email':'','role':'guest'}}

    @app.post('/api/v1/auth/refresh')
    def refresh(body:Refresh):
        with db.connect(write=True) as c:
            row=c.execute('''SELECT s.* FROM sessions s JOIN users u ON u.id=s.user_id
                WHERE refresh_hash=? AND refresh_expires>? AND u.active=1''',(digest(body.refresh_token),time.time())).fetchone()
            if not row: raise HTTPException(401,'La sesión ha caducado')
            return svc.tokens(c,row['user_id'],row['id'])

    @app.post('/api/v1/auth/logout')
    def logout(u=Depends(user)):
        with db.connect(write=True) as c: c.execute('DELETE FROM sessions WHERE id=?',(u['session_id'],))
        return {'ok':True}

    @app.get('/api/v1/me')
    def me(u=Depends(user)): return svc.public_user(u)

    @app.get('/api/v1/categories')
    def categories(u=Depends(user)):
        with db.connect() as c:
            return [r[0] for r in c.execute('SELECT DISTINCT category FROM products WHERE active=1 ORDER BY category')]

    @app.get('/api/v1/products')
    def products(u=Depends(user),include_inactive:bool=False):
        if include_inactive: svc.require_role(u,('admin',))
        with db.connect() as c:
            return [{**dict(r),'active':bool(r['active'])} for r in c.execute('SELECT * FROM products WHERE active=1 OR ?=1 ORDER BY category,name',(int(include_inactive),))]

    @app.post('/api/v1/orders',status_code=201)
    def create(body:CreateOrder,u=Depends(user),key=Depends(idempotency)):
        return svc.create_order(db,u,body,key)

    def orders_for(u,active=False):
        with db.connect() as c:
            rows=c.execute('''SELECT id FROM orders WHERE (user_id=? OR ?=1)
                AND (?=0 OR status!='delivered') ORDER BY created_at DESC LIMIT 200''',
                (u['id'],int(u['role'] in svc.STAFF),int(active)))
            return [svc.read_order(c,r['id'],u) for r in rows.fetchall()]

    @app.get('/api/v1/orders')
    def orders(u=Depends(user)): return orders_for(u)

    @app.get('/api/v1/orders/{oid}')
    def detail(oid:str,u=Depends(user)):
        with db.connect() as c: return svc.read_order(c,oid,u)

    @app.get('/api/v1/orders/{oid}/pickup-code')
    def pickup(oid:str,u=Depends(user)):
        with db.connect() as c:
            order=svc.read_order(c,oid,u)
            if order['user_id']!=u['id']: raise HTTPException(403,'Solo el cliente puede obtener su QR')
            if order['status']=='delivered': raise HTTPException(409,'Pedido ya entregado')
            return {'code':c.execute('SELECT pickup_code FROM orders WHERE id=?',(oid,)).fetchone()[0]}

    @app.get('/api/v1/cashier/orders')
    def queue(active:bool=True,u=Depends(user)):
        svc.require_role(u,svc.STAFF)
        return orders_for(u,active)

    @app.post('/api/v1/cashier/resolve-code')
    def resolve(body:Resolve,u=Depends(user)):
        svc.require_role(u,svc.STAFF)
        with db.connect() as c:
            r=c.execute('SELECT id,status FROM orders WHERE pickup_code=?',(body.code,)).fetchone()
            if not r: raise HTTPException(404,'Código no encontrado')
            if r['status']=='delivered': raise HTTPException(409,'Este código ya fue utilizado')
            return svc.read_order(c,r['id'],u)

    @app.patch('/api/v1/cashier/orders/{oid}/status')
    def status(oid:str,body:Status,u=Depends(user)): return svc.update_status(db,u,oid,body.status)

    @app.post('/api/v1/cashier/orders/{oid}/deliver')
    def deliver(oid:str,u=Depends(user),key=Depends(idempotency)): return svc.deliver(db,u,oid,key)

    @app.get('/api/v1/admin/statistics')
    def statistics(period:str='today',u=Depends(user)):
        svc.require_role(u,('admin',))
        from .analytics import report
        return report(db,period)

    @app.post('/api/v1/admin/products',status_code=201)
    def new_product(body:ProductInput,u=Depends(user)):
        svc.require_role(u,('admin',))
        pid='MENU-'+uuid.uuid4().hex[:8].upper()
        with db.connect(write=True) as c:
            c.execute('INSERT INTO products(id,name,description,ingredients,category,price,stock,image_url,active,offer_price,offer_label) VALUES(?,?,?,?,?,?,?,?,?,?,?)',
                (pid,body.name,body.description,body.ingredients,body.category,body.price,body.stock,
                 str(body.image_url) if body.image_url else None,int(body.active),body.offer_price,body.offer_label))
            svc.event(c,'catalog.updated')
        return {'id':pid}

    @app.patch('/api/v1/admin/products/{pid}')
    def edit(pid:str,body:ProductEdit,u=Depends(user)):
        svc.require_role(u,('admin',))
        with db.connect(write=True) as c:
            r=c.execute('SELECT * FROM products WHERE id=?',(pid,)).fetchone()
            if not r: raise HTTPException(404,'Producto no encontrado')
            values={**dict(r),**body.model_dump(exclude_unset=True)}
            if values['offer_price'] is not None and values['offer_price'] >= values['price']:
                raise HTTPException(422,'La oferta debe ser menor al precio regular')
            c.execute('UPDATE products SET name=?,description=?,ingredients=?,category=?,price=?,active=?,offer_price=?,offer_label=? WHERE id=?',
                (values['name'],values['description'],values['ingredients'],values['category'],values['price'],int(values['active']),values['offer_price'],values['offer_label'],pid))
            svc.event(c,'catalog.updated')
        return {'ok':True}

    @app.post('/api/v1/admin/products/{pid}/stock-adjustments')
    def stock(pid:str,body:Stock,u=Depends(user)):
        svc.require_role(u,('admin',))
        with db.connect(write=True) as c:
            if c.execute('UPDATE products SET stock=stock+? WHERE id=? AND stock+? BETWEEN 0 AND 1000000',
                         (body.delta,pid,body.delta)).rowcount!=1:
                raise HTTPException(409,'Ajuste inválido o producto inexistente')
            c.execute('INSERT INTO stock_adjustments(product_id,actor_id,delta,created_at) VALUES(?,?,?,?)',
                      (pid,u['id'],body.delta,svc.now()))
            svc.event(c,'catalog.updated')
        return {'ok':True}

    @app.get('/api/v1/events')
    async def events(request:Request,u=Depends(user),last_event_id:Annotated[int,Header(ge=0)]=0):
        credentials=request.headers['authorization'].split(' ',1)[1]
        async def stream():
            cursor=last_event_id
            yield 'event: sync\ndata: {}\n\n'
            while not await request.is_disconnected():
                try: await run_in_threadpool(svc.authenticate,db,credentials)
                except HTTPException: return
                rows=await run_in_threadpool(svc.visible_events,db,u,cursor)
                for row in rows:
                    cursor=row['id']
                    yield f'id: {cursor}\nevent: update\ndata: {json.dumps(row)}\n\n'
                if not rows: yield ': heartbeat\n\n'
                await asyncio.sleep(1)
        return StreamingResponse(stream(),media_type='text/event-stream',headers={'X-Accel-Buffering':'no'})

    return app


app=create_app()
