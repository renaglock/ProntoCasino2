import json
import sqlite3
from contextlib import contextmanager
from pathlib import Path

from .security import hash_password

SCHEMA = '''
CREATE TABLE IF NOT EXISTS users (
 id TEXT PRIMARY KEY, name TEXT NOT NULL, email TEXT UNIQUE NOT NULL,
 password_hash TEXT NOT NULL, salt TEXT NOT NULL,
 role TEXT NOT NULL CHECK(role IN ('client','cashier','admin','guest')),
 active INTEGER NOT NULL DEFAULT 1
);
CREATE TABLE IF NOT EXISTS sessions (
 id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id),
 access_hash TEXT UNIQUE NOT NULL, refresh_hash TEXT UNIQUE NOT NULL,
 access_expires REAL NOT NULL, refresh_expires REAL NOT NULL
);
CREATE TABLE IF NOT EXISTS products (
 id TEXT PRIMARY KEY, name TEXT NOT NULL, description TEXT NOT NULL DEFAULT '',
 ingredients TEXT NOT NULL DEFAULT '', category TEXT NOT NULL,
 price INTEGER NOT NULL CHECK(price>=0), stock INTEGER NOT NULL CHECK(stock>=0),
 image_url TEXT, active INTEGER NOT NULL DEFAULT 1
);
CREATE TABLE IF NOT EXISTS daily_sequences (day TEXT PRIMARY KEY, value INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS orders (
 id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id),
 comanda INTEGER NOT NULL, day TEXT NOT NULL, total INTEGER NOT NULL CHECK(total>=0),
 status TEXT NOT NULL CHECK(status IN ('pending','confirmed','ready','delivered','cancelled')),
 pickup_code TEXT UNIQUE NOT NULL, created_at TEXT NOT NULL, delivered_at TEXT,
 UNIQUE(day,comanda)
);
CREATE TABLE IF NOT EXISTS order_items (
 order_id TEXT NOT NULL REFERENCES orders(id), product_id TEXT NOT NULL REFERENCES products(id),
 name TEXT NOT NULL, quantity INTEGER NOT NULL CHECK(quantity>0),
 unit_price INTEGER NOT NULL CHECK(unit_price>=0), PRIMARY KEY(order_id,product_id)
);
CREATE TABLE IF NOT EXISTS payments (
 order_id TEXT PRIMARY KEY REFERENCES orders(id), amount INTEGER NOT NULL,
 method TEXT NOT NULL CHECK(method='simulated'), is_simulated INTEGER NOT NULL CHECK(is_simulated=1)
);
CREATE TABLE IF NOT EXISTS idempotency_keys (
 user_id TEXT NOT NULL REFERENCES users(id), scope TEXT NOT NULL, key TEXT NOT NULL,
 fingerprint TEXT NOT NULL, order_id TEXT NOT NULL REFERENCES orders(id),
 PRIMARY KEY(user_id,scope,key)
);
CREATE TABLE IF NOT EXISTS order_events (
 id INTEGER PRIMARY KEY AUTOINCREMENT, user_id TEXT REFERENCES users(id),
 order_id TEXT REFERENCES orders(id), kind TEXT NOT NULL, created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS stock_adjustments (
 id INTEGER PRIMARY KEY AUTOINCREMENT, product_id TEXT NOT NULL REFERENCES products(id),
 actor_id TEXT NOT NULL REFERENCES users(id), delta INTEGER NOT NULL, created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS orders_owner ON orders(user_id,created_at);
CREATE INDEX IF NOT EXISTS events_owner ON order_events(user_id,id);
CREATE TABLE IF NOT EXISTS pickup_verifications (
 token_hash TEXT PRIMARY KEY, order_id TEXT NOT NULL REFERENCES orders(id),
 actor_id TEXT NOT NULL REFERENCES users(id), session_id TEXT NOT NULL,
 expires_at REAL NOT NULL, used_at TEXT
);
CREATE TABLE IF NOT EXISTS cancellations (
 order_id TEXT PRIMARY KEY REFERENCES orders(id), actor_id TEXT NOT NULL REFERENCES users(id),
 reason TEXT NOT NULL, previous_status TEXT NOT NULL CHECK(previous_status IN ('ready','delivered')),
 refund_amount INTEGER NOT NULL CHECK(refund_amount>=0),
 is_simulated INTEGER NOT NULL CHECK(is_simulated=1), created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS wallets (
 user_id TEXT PRIMARY KEY REFERENCES users(id), balance INTEGER NOT NULL CHECK(balance>=0), created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS demo_cards (
 id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id), name TEXT NOT NULL, last4 TEXT NOT NULL,
 balance INTEGER NOT NULL CHECK(balance>=0), active INTEGER NOT NULL DEFAULT 1, created_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS cards_owner ON demo_cards(user_id);
CREATE TABLE IF NOT EXISTS wallet_transfers (
 id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id), card_id TEXT NOT NULL REFERENCES demo_cards(id),
 amount INTEGER NOT NULL CHECK(amount>0), created_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS wallet_movements (
 id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id), card_id TEXT REFERENCES demo_cards(id),
 kind TEXT NOT NULL CHECK(kind IN ('initial','purchase','top_up','refund')), amount INTEGER NOT NULL,
 balance_after INTEGER NOT NULL CHECK(balance_after>=0), description TEXT NOT NULL,
 order_id TEXT REFERENCES orders(id), transfer_id TEXT REFERENCES wallet_transfers(id),
 created_at TEXT NOT NULL, is_simulated INTEGER NOT NULL CHECK(is_simulated=1)
);
CREATE INDEX IF NOT EXISTS movements_owner ON wallet_movements(user_id,created_at);
CREATE UNIQUE INDEX IF NOT EXISTS movement_order_once ON wallet_movements(order_id,kind) WHERE order_id IS NOT NULL;
CREATE TABLE IF NOT EXISTS wallet_operations (
 user_id TEXT NOT NULL REFERENCES users(id), scope TEXT NOT NULL, key TEXT NOT NULL,
 fingerprint TEXT NOT NULL, result_id TEXT NOT NULL, PRIMARY KEY(user_id,scope,key)
);

'''


class Database:
    def __init__(self, path: str):
        self.path = path

    @contextmanager
    def connect(self, write=False):
        conn = sqlite3.connect(self.path, timeout=10, isolation_level=None)
        conn.row_factory = sqlite3.Row
        conn.execute('PRAGMA foreign_keys=ON')
        conn.execute('PRAGMA busy_timeout=10000')
        try:
            conn.execute('BEGIN IMMEDIATE' if write else 'BEGIN')
            yield conn
            conn.commit()
        except BaseException:
            conn.rollback()
            raise
        finally:
            conn.close()

    def initialize(self, demo=False):
        Path(self.path).parent.mkdir(parents=True, exist_ok=True)
        with sqlite3.connect(self.path) as conn:
            conn.execute('PRAGMA journal_mode=WAL')
            version = conn.execute('PRAGMA user_version').fetchone()[0]
            if version > 6:
                raise RuntimeError('Database schema is newer than this API')
            # Rebuild only the parent table to extend its CHECK constraint.
            # Disabling FKs happens before BEGIN; all copies and checks are atomic.
            conn.execute('PRAGMA foreign_keys=OFF')
            try:
                conn.executescript('BEGIN IMMEDIATE;\n'+SCHEMA)
                columns = {r[1] for r in conn.execute('PRAGMA table_info(products)')}
                for name, sql in [('offer_price','INTEGER'),('offer_label',"TEXT NOT NULL DEFAULT ''")]:
                    if name not in columns:
                        conn.execute(f'ALTER TABLE products ADD COLUMN {name} {sql}')
                if 'unit_cost' not in columns:
                    conn.execute("ALTER TABLE products ADD COLUMN unit_cost INTEGER CHECK(unit_cost>=0)")
                item_columns = {r[1] for r in conn.execute('PRAGMA table_info(order_items)')}
                if 'unit_cost' not in item_columns:
                    conn.execute("ALTER TABLE order_items ADD COLUMN unit_cost INTEGER CHECK(unit_cost>=0)")
                if version in (1,2):
                    conn.execute("""CREATE TABLE orders_v3 (
                        id TEXT PRIMARY KEY, user_id TEXT NOT NULL REFERENCES users(id),
                        comanda INTEGER NOT NULL, day TEXT NOT NULL, total INTEGER NOT NULL CHECK(total>=0),
                        status TEXT NOT NULL CHECK(status IN ('pending','confirmed','ready','delivered','cancelled')),
                        pickup_code TEXT UNIQUE NOT NULL, created_at TEXT NOT NULL, delivered_at TEXT,
                        UNIQUE(day,comanda))""")
                    conn.execute('INSERT INTO orders_v3 SELECT * FROM orders')
                    conn.execute('DROP TABLE orders')
                    conn.execute('ALTER TABLE orders_v3 RENAME TO orders')
                    conn.execute('CREATE INDEX orders_owner ON orders(user_id,created_at)')
                if conn.execute('PRAGMA foreign_key_check').fetchone():
                    raise RuntimeError('Migration failed foreign key validation')
                payment_columns={r[1] for r in conn.execute('PRAGMA table_info(payments)')}
                for name,sql in [('source',"TEXT NOT NULL DEFAULT 'legacy' CHECK(source IN ('legacy','wallet','card'))"),
                                 ('card_id','TEXT REFERENCES demo_cards(id)'),
                                 ('source_label',"TEXT NOT NULL DEFAULT 'Pago simulado anterior'")]:
                    if name not in payment_columns:
                        conn.execute(f'ALTER TABLE payments ADD COLUMN {name} {sql}')
                order_columns={r[1] for r in conn.execute('PRAGMA table_info(orders)')}
                if 'note' not in order_columns:
                    conn.execute("ALTER TABLE orders ADD COLUMN note TEXT NOT NULL DEFAULT '' CHECK(length(note)<=500)")
                conn.execute("""CREATE TABLE IF NOT EXISTS order_tickets (
                    serial INTEGER PRIMARY KEY AUTOINCREMENT,
                    order_id TEXT NOT NULL UNIQUE REFERENCES orders(id)
                )""")
                # Allocate in the same transaction as payment, including legacy payment writers.
                conn.execute("""CREATE TRIGGER IF NOT EXISTS ticket_after_payment
                    AFTER INSERT ON payments BEGIN
                        INSERT INTO order_tickets(order_id) VALUES(NEW.order_id);
                    END""")
                conn.execute("""INSERT INTO order_tickets(order_id)
                    SELECT o.id FROM orders o JOIN payments p ON p.order_id=o.id
                    WHERE NOT EXISTS (SELECT 1 FROM order_tickets t WHERE t.order_id=o.id)
                    ORDER BY o.created_at,o.id""")
                conn.execute('PRAGMA user_version=6')
                conn.commit()
            except BaseException:
                conn.rollback()
                raise
            finally:
                conn.execute('PRAGMA foreign_keys=ON')
        if demo:
            self.seed_demo()

    def seed_demo(self):
        accounts = [
            ('EST-01', 'Renato Escárate', 'renato@uct.cl', 'Renato2026!', 'client'),
            ('EST-02', 'Estudiante de prueba', 'estudiante2@uct.cl', 'Estudiante2026!', 'client'),
            ('CAJ-01', 'Cristian', 'cristian@uct.cl', 'Cristian2026!', 'cashier'),
            ('ADM-01', 'Administrador', 'admin@uct.cl', 'Admin2026!', 'admin'),
        ]
        with self.connect(write=True) as conn:
            for uid, name, email, password, role in accounts:
                if not conn.execute('SELECT 1 FROM users WHERE id=?', (uid,)).fetchone():
                    hashed, salt = hash_password(password)
                    conn.execute('INSERT INTO users(id,name,email,password_hash,salt,role) VALUES(?,?,?,?,?,?)',
                                 (uid, name, email, hashed, salt, role))
            if not conn.execute('SELECT 1 FROM products LIMIT 1').fetchone():
                catalog = json.loads((Path(__file__).parent / 'catalog.json').read_text())
                for p in catalog:
                    conn.execute('''INSERT INTO products(id,name,description,ingredients,category,price,stock,image_url,active)
                                    VALUES(?,?,?,?,?,?,?,?,?)''',
                                 (p['id'],p['name'],p['description'],p['ingredients'],p['category'],
                                  p['price'],p['stock'],p.get('image_url'),p['active']))
