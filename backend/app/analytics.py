"""Admin statistics over the full database, not the client's last 200 orders."""
from datetime import datetime, timedelta
from statistics import median, pstdev
from zoneinfo import ZoneInfo
from fastapi import HTTPException


def report(db, period):
    today = datetime.now(ZoneInfo('America/Santiago')).date()
    days = {'today': 1, 'week': 7, 'month': 30, 'all': None}
    if period not in days:
        raise HTTPException(422, 'Período inválido')
    start = (today - timedelta(days=days[period]-1)).isoformat() if days[period] else '0001-01-01'
    with db.connect() as c:
        summary = dict(c.execute('''SELECT COUNT(*) total_orders,
            COALESCE(SUM(status='delivered'),0) delivered_count,
            COALESCE(SUM(status!='delivered'),0) active_count,
            COALESCE(SUM(CASE WHEN status='delivered' THEN total ELSE 0 END),0) total_collected,
            COALESCE(AVG(CASE WHEN status='delivered' THEN total END),0) average_ticket
            FROM orders WHERE day>=? AND day<=?''', (start,today.isoformat())).fetchone())
        categories = [dict(r) for r in c.execute('''SELECT p.category name, SUM(i.quantity*i.unit_price) amount, SUM(i.quantity) quantity
            FROM order_items i JOIN orders o ON o.id=i.order_id JOIN products p ON p.id=i.product_id
            WHERE o.status='delivered' AND o.day>=? AND o.day<=?
            GROUP BY p.category ORDER BY amount DESC,p.category''',(start,today.isoformat()))]
        top = [dict(r) for r in c.execute('''SELECT i.product_id id, MAX(i.name) name,
            SUM(i.quantity) quantity, SUM(i.quantity*i.unit_price) amount
            FROM order_items i JOIN orders o ON o.id=i.order_id
            WHERE o.status='delivered' AND o.day>=? AND o.day<=?
            GROUP BY i.product_id ORDER BY quantity DESC,amount DESC,i.product_id LIMIT 10''',(start,today.isoformat()))]
        units=c.execute('''SELECT COALESCE(SUM(i.quantity),0) FROM order_items i JOIN orders o ON o.id=i.order_id
            WHERE o.status='delivered' AND o.day>=? AND o.day<=?''',(start,today.isoformat())).fetchone()[0]
        totals=[r[0] for r in c.execute("SELECT total FROM orders WHERE status='delivered' AND day>=? AND day<=?",(start,today.isoformat()))]
        statuses=[dict(r) for r in c.execute('SELECT status,COUNT(*) count FROM orders WHERE day>=? AND day<=? GROUP BY status',(start,today.isoformat()))]
    return {**summary,'median_ticket':round(median(totals)) if totals else 0,'standard_deviation':round(pstdev(totals)) if totals else 0,'average_ticket':round(summary['average_ticket']), 'units_sold':units,
            'delivery_rate': round(100*summary['delivered_count']/summary['total_orders'],1) if summary['total_orders'] else 0,
            'categories':categories,'top_products':top,'statuses':statuses,'is_simulated':True}
