"""Initialize the dedicated remote demo database with operator-provided accounts."""
import json
import os
import sys
from pathlib import Path

from app import database
from app.security import hash_password

db = database.Database(os.environ["PRONTO_DB"])
accounts = json.load(sys.stdin)
db.initialize()
with db.connect(write=True) as conn:
    for account in accounts:
        uid, name, email, role, password = (account[key] for key in
                                         ("id", "name", "email", "role", "password"))
        if conn.execute("SELECT 1 FROM users WHERE id=?", (uid,)).fetchone():
            continue
        hashed, salt = hash_password(password)
        conn.execute("INSERT INTO users(id,name,email,password_hash,salt,role) VALUES(?,?,?,?,?,?)",
                     (uid, name, email, hashed, salt, role))
    if not conn.execute("SELECT 1 FROM products LIMIT 1").fetchone():
        catalog = json.loads((Path(database.__file__).with_name("catalog.json")).read_text())
        conn.executemany("""
            INSERT INTO products(id,name,description,ingredients,category,price,stock,image_url,active)
            VALUES(:id,:name,:description,:ingredients,:category,:price,:stock,:image_url,:active)
        """, [{"image_url": None, **product} for product in catalog])
