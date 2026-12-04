"""Printable sales report based on the same snapshot as the admin dashboard."""
from io import BytesIO
from xml.sax.saxutils import escape

from reportlab.lib import colors
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import getSampleStyleSheet
from reportlab.platypus import SimpleDocTemplate, Paragraph, Table, TableStyle, Spacer, KeepTogether


def sales_pdf(stats):
    stream = BytesIO()
    document = SimpleDocTemplate(stream, pagesize=A4, leftMargin=40, rightMargin=40,
                                 topMargin=48, bottomMargin=42, title='Pronto Casino UCT · Ventas')
    styles = getSampleStyleSheet()
    navy = colors.HexColor('#10386c')
    styles['Heading1'].textColor = styles['Heading2'].textColor = navy
    money = lambda n: ('$' + f'{n:,}'.replace(',', '.')) if n is not None else 'Sin costo registrado'
    p = lambda value: Paragraph(escape(str(value)), styles['BodyText'])
    periods = {'today':'Día','week':'Semana','month':'Mes','all':'Histórico'}
    period = periods[stats['period']]
    dates = f"Hasta {stats['end_date']}" if period=='Histórico' else f"{stats['start_date']} al {stats['end_date']}"
    content = [Paragraph('Informe de ventas', styles['Heading1']), p(f'{period} · {dates} · CLP simulados')]

    def section(title, headers, rows, widths):
        def grid(items):
            table = Table(items, colWidths=widths, repeatRows=1, hAlign='LEFT')
            table.setStyle(TableStyle([
                ('BACKGROUND',(0,0),(-1,0),navy), ('TEXTCOLOR',(0,0),(-1,0),colors.white),
                ('ROWBACKGROUNDS',(0,1),(-1,-1),[colors.HexColor('#f0f4f8'),colors.white]),
                ('VALIGN',(0,0),(-1,-1),'TOP'), ('TOPPADDING',(0,0),(-1,-1),5),
                ('BOTTOMPADDING',(0,0),(-1,-1),5)]))
            return table
        title = Paragraph(title, styles['Heading2'])
        items = [headers] + [[p(cell) for cell in row] for row in rows]
        if len(items)==1:
            content.extend([title,p('Sin ventas en este período.')])
        else:
            content.extend([title,grid(items)])

    section('Resultados', ['Indicador','Valor'], [
        ('Ventas de comandas entregadas', money(stats['total_collected'])),
        ('Costo de los productos vendidos', money(stats['cost_of_sales'])),
        ('Ganancia bruta', money(stats['gross_profit'])),
        ('Devoluciones', money(stats['total_refunded'])), ('Ticket promedio', money(stats['average_ticket'])),
        ('Ticket mediano / desviación estándar', f"{money(stats['median_ticket'])} / {money(stats['standard_deviation'])}"),
        ('Comandas totales / entregadas', f"{stats['total_orders']} / {stats['delivered_count']}"),
        ('Activas / anuladas', f"{stats['active_count']} / {stats['cancelled_count']}"),
        ('Unidades vendidas',stats['units_sold']), ('Tasa de entrega',f"{stats['delivery_rate']} %")], [300,200])
    if stats['units_missing_cost']:
        content.append(p(f"Falta el costo al vender para {stats['units_missing_cost']} unidades. La ganancia del período está pendiente."))
    for title,key in [('Ventas por categoría','categories'),('Productos más vendidos','top_products'),
                      ('Productos menos vendidos','least_products')]:
        section(title,['Categoría' if key=='categories' else 'Producto','Unidades','Ventas'],
                [(v['name'],v['quantity'],money(v['amount'])) for v in stats[key]], [320,65,115])

    def footer(canvas, doc):
        canvas.setFont('Helvetica',9)
        canvas.setFillColor(navy)
        canvas.drawString(40,22,'Pronto Casino UCT')
        canvas.drawRightString(A4[0]-40,22,f'Página {doc.page}')
    document.build(content,onFirstPage=footer,onLaterPages=footer)
    return stream.getvalue()
