"""Admin statistics over the full database, not the client's last 200 orders."""
from datetime import datetime, timedelta
from calendar import monthrange
from statistics import median, pstdev
from zoneinfo import ZoneInfo
from fastapi import HTTPException


def report(db, period, anchor=None):
    day = anchor or datetime.now(ZoneInfo('America/Santiago')).date()
    start = end = day
    if period == 'week':
        start = day - timedelta(days=day.weekday())
        end = start + timedelta(days=6)
    elif period == 'month':
        start = day.replace(day=1)
        end = day.replace(day=monthrange(day.year, day.month)[1])
    elif period == 'all':
        start = day.replace(year=1, month=1, day=1)
    elif period != 'today':
        raise HTTPException(422, 'Período inválido')
    start, end = start.isoformat(), end.isoformat()
    with db.connect() as c:
        summary = dict(c.execute('''SELECT COUNT(*) total_orders,
            COALESCE(SUM(status='delivered'),0) delivered_count,
            COALESCE(SUM(status IN ('pending','confirmed','ready')),0) active_count,
            COALESCE(SUM(CASE WHEN status='delivered' THEN total ELSE 0 END),0) total_collected,
            COALESCE(AVG(CASE WHEN status='delivered' THEN total END),0) average_ticket
            FROM orders WHERE day>=? AND day<=?''', (start,end)).fetchone())
        cancellations = dict(c.execute("""SELECT COUNT(*) cancelled_count,COALESCE(SUM(c.refund_amount),0) total_refunded
            FROM cancellations c JOIN orders o ON o.id=c.order_id WHERE o.day>=? AND o.day<=?""",(start,end)).fetchone())
        categories = [dict(r) for r in c.execute('''SELECT p.category name, SUM(i.quantity*i.unit_price) amount, SUM(i.quantity) quantity
            FROM order_items i JOIN orders o ON o.id=i.order_id JOIN products p ON p.id=i.product_id
            WHERE o.status='delivered' AND o.day>=? AND o.day<=?
            GROUP BY p.category ORDER BY amount DESC,p.category''',(start,end))]
        top = [dict(r) for r in c.execute('''SELECT i.product_id id, MAX(i.name) name,
            SUM(i.quantity) quantity, SUM(i.quantity*i.unit_price) amount
            FROM order_items i JOIN orders o ON o.id=i.order_id
            WHERE o.status='delivered' AND o.day>=? AND o.day<=?
            GROUP BY i.product_id ORDER BY quantity DESC,amount DESC,i.product_id LIMIT 10''',(start,end))]
        least = [dict(row) for row in c.execute("""
            WITH sales AS (
                SELECT i.product_id, SUM(i.quantity) quantity, SUM(i.quantity*i.unit_price) amount
                FROM order_items i JOIN orders o ON o.id=i.order_id
                WHERE o.status='delivered' AND o.day BETWEEN ? AND ? GROUP BY i.product_id
            )
            SELECT p.id, p.name, COALESCE(s.quantity,0) quantity, COALESCE(s.amount,0) amount
            FROM products p LEFT JOIN sales s ON s.product_id=p.id
            WHERE p.active=1 OR s.quantity IS NOT NULL
            ORDER BY quantity, amount, p.name, p.id LIMIT 10""", (start,end))]
        cost, missing = c.execute("""
            SELECT COALESCE(SUM(i.unit_cost*i.quantity),0),
                   COALESCE(SUM(CASE WHEN i.unit_cost IS NULL THEN i.quantity ELSE 0 END),0)
            FROM order_items i JOIN orders o ON o.id=i.order_id
            WHERE o.status='delivered' AND o.day BETWEEN ? AND ?""", (start,end)).fetchone()
        units=c.execute('''SELECT COALESCE(SUM(i.quantity),0) FROM order_items i JOIN orders o ON o.id=i.order_id
            WHERE o.status='delivered' AND o.day>=? AND o.day<=?''',(start,end)).fetchone()[0]
        totals=[r[0] for r in c.execute("SELECT total FROM orders WHERE status='delivered' AND day>=? AND day<=?",(start,end))]
        statuses=[dict(r) for r in c.execute('SELECT status,COUNT(*) count FROM orders WHERE day>=? AND day<=? GROUP BY status',(start,end))]
    return {**summary,**cancellations,'median_ticket':round(median(totals)) if totals else 0,'standard_deviation':round(pstdev(totals)) if totals else 0,'average_ticket':round(summary['average_ticket']), 'units_sold':units,
            'delivery_rate': round(100*summary['delivered_count']/summary['total_orders'],1) if summary['total_orders'] else 0,
            'start_date':start,'end_date':end,'period':period,'least_products':least,
            'gross_profit':None if missing else summary['total_collected']-cost,
            'cost_of_sales':None if missing else cost,'units_missing_cost':missing,
            'categories':categories,'top_products':top,'statuses':statuses,'is_simulated':True}
