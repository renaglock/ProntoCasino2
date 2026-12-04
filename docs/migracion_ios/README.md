# Pronto Casino: MVP SwiftUI + Python

La app Kivy (`main.py`, `punto_casino/`) permanece como referencia sin modificaciones.
El cliente iOS usa una API HTTPS y una sola base SQLite en el servidor. No comparte
archivos SQLite ni JSON entre dispositivos. Esta versión es de pruebas, con pagos
simulados y cuentas demo explícitas; no es un despliegue de producción.

## Implementación

- `backend/app/main.py`: FastAPI, contrato OpenAPI en `/docs`, RBAC y SSE.
- `openapi.json`: contrato exportado de esta implementación para revisar rutas y esquemas.
- `backend/app/services.py`: autenticación, pedidos, entrega y transacciones.
- `backend/app/database.py`: SQLite WAL, esquema v1 y semillas idempotentes.
- `backend/app/catalog.json`: snapshot del catálogo existente, sin promociones.
- `ios/ProntoCasino.xcodeproj`: proyecto nativo, sin dependencias Swift externas.
- `ios/ProntoCasino/`: SwiftUI, cliente HTTPS, Keychain, cámara y Core Image para QR.
- `deploy/`: certificado HTTPS de desarrollo, arranque local y ejemplo Caddy.

La nueva DB comienza con cuentas demo y un snapshot del catálogo, no con el historial
ni los hashes de la aplicación Kivy. Los JSON y SQLite originales se conservan.
El precio regular de los productos en oferta se utiliza en esta versión sin promos.
Los productos no tienen fotografías de origen: las tarjetas muestran un marcador
explícito y soportan `image_url` HTTPS. No se incluyen imágenes externas ficticias.

## Arranque del backend (desde la raíz del repositorio)

```bash
python3.12 -m venv backend/.venv
backend/.venv/bin/python -m pip install -r backend/requirements.lock.txt
python3 deploy/create_dev_cert.py
sh deploy/run_demo.sh
```

El script activa `PRONTO_DEMO=1`, crea `backend/var/pronto.sqlite3` y escucha únicamente
en `https://127.0.0.1:8443`. La app usa `https://localhost:8443` por defecto.
`PRONTO_DB` permite seleccionar otra DB; `PRONTO_DEMO=0` evita crear cuentas demo.
El módulo API no crea usuarios si no se habilita explícitamente el modo demo.

Los certificados locales duran 30 días. `deploy/certs/` contiene claves privadas y
está excluido de Git. El script conserva la CA y renueva el certificado servidor;
si caduca la CA, archiva esa carpeta, genera una nueva y vuelve a confiar en ella.
No hay excepciones ATS ni delegados que acepten certificados inválidos.

## Simulador

```bash
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
xcrun simctl list devices available
# Sustituir SIMULATOR_ID por el identificador mostrado; arrancarlo si está apagado.
xcrun simctl boot SIMULATOR_ID
xcrun simctl bootstatus SIMULATOR_ID -b
xcrun simctl keychain SIMULATOR_ID add-root-cert deploy/certs/ca.crt
```

Abre `ios/ProntoCasino.xcodeproj` en Xcode, selecciona el scheme `ProntoCasino` y el
simulador, y ejecuta Run. El deployment target inicial es iOS 17; se compiló con el
SDK instalado de iOS 27.2. La firma Personal Team se configura al pasar a un iPhone.

También se puede compilar desde terminal:

```bash
xcodebuild -project ios/ProntoCasino.xcodeproj -scheme ProntoCasino \
  -sdk iphonesimulator -configuration Debug -derivedDataPath ios/build \
  CODE_SIGNING_ALLOWED=NO build
```

Si añades archivos Swift fuera de Xcode, regenera las referencias con:

```bash
python3 ios/tools/generate_project.py
```

El generador reescribe la configuración del proyecto; no ejecutarlo después de
personalizar firma o targets sin revisar el diff.

## Cuentas de prueba

| Rol | Correo | Contraseña |
|---|---|---|
| Estudiante | renato@uct.cl | Renato2026! |
| Segundo estudiante | estudiante2@uct.cl | Estudiante2026! |
| Cajero | cristian@uct.cl | Cristian2026! |
| Admin | admin@uct.cl | Admin2026! |

Las cuentas se seleccionan en la pantalla de login. Caja y administración están en
Cuenta y solo aparecen para sus roles; el backend valida además todos los permisos.

## Flujo de prueba

1. Estudiante: Menú → Agregar → Carrito → Confirmar pedido.
2. Pedidos → comanda → QR. El pago indica siempre que es simulado.
3. Cajero, en otro cliente: Cuenta → Caja y cocina → escanear o abrir comanda.
4. Confirmar preparación → Marcar listo → Confirmar entrega.
5. El estudiante recibe el cambio mediante SSE mientras la app está activa.

En simulador no se usa la cámara: abre la comanda desde la cola o pega el código
compartido desde el detalle del estudiante. La lectura óptica requiere iPhone y
permiso de cámara. Los tokens se guardan en Keychain por URL de servidor.
Al volver del segundo plano o reconectar se vuelve a consultar el estado.
No se incluyen notificaciones push ni ejecución permanente en segundo plano.

## iPhone físico: siguiente etapa

1. Conectar el iPhone, confiar en el Mac y habilitar Developer Mode.
2. Xcode → Settings → Apple Accounts: iniciar sesión.
3. Target ProntoCasino → Signing & Capabilities → Personal Team y bundle ID propio.
4. Conectar Mac y ambos iPhone a la misma red.
5. Obtener la IP LAN del Mac (por ejemplo `ipconfig getifaddr en0`; la interfaz puede variar).
6. Regenerar certificado incluyendo esa IP: `python3 deploy/create_dev_cert.py 192.168.1.20`.
7. Reiniciar backend: `PRONTO_HOST=0.0.0.0 sh deploy/run_demo.sh`.
8. Transferir **solo** `deploy/certs/ca.crt` a los dispositivos de prueba, instalar
   el perfil y habilitar confianza completa para esa CA en Ajustes. Nunca transferir claves.
9. Configurar `https://192.168.1.20:8443` en el login de ambos dispositivos y permitir
   el acceso a red local. `localhost` en un iPhone apunta al propio teléfono, no al Mac.
10. Ejecutar desde Xcode y probar el QR entre ambos teléfonos.

Si se prefiere evitar instalar una CA de pruebas, desplegar el backend detrás de un
proxy con dominio y certificado público confiable. `Caddyfile.example` es una base;
no hay hosting ni dominio desplegados por este cambio.

## Pruebas

```bash
backend/.venv/bin/python -m pytest backend/tests -q
# Requiere backend demo HTTPS activo; crea un pedido demo y oculta su producto al terminar.
backend/.venv/bin/python backend/tests/https_smoke.py
# Requiere simulador con la CA confiable y backend demo activo.
xcodebuild -project ios/ProntoCasino.xcodeproj -scheme ProntoCasino \
  -destination 'platform=iOS Simulator,id=SIMULATOR_ID' \
  -derivedDataPath ios/build -parallel-testing-enabled NO test
```

Las pruebas cubren stock concurrente, rollback, autorización, reintentos, rotación y
revocación de tokens, persistencia tras reinicio, catálogo y entrega. La prueba HTTPS
usa dos sesiones independientes y verifica el evento SSE de entrega. La prueba de
interfaz verifica el login, carrito y creación del pedido en SwiftUI.

## Contrato y límites

- Importes enteros en CLP; instantes UTC; número de comanda diario en America/Santiago.
- Pedidos: pending → confirmed → ready → delivered.
- `POST /api/v1/orders` y `POST /api/v1/cashier/orders/{id}/deliver` requieren
  `Idempotency-Key` (8–128 caracteres). Reusar una clave con otro cuerpo devuelve 409.
- `BEGIN IMMEDIATE` serializa escrituras; descuento condicional y pedido/pago/detalle
  se confirman juntos. Un error revierte todo. No hay pagos reales.
- QR aleatorio, sin datos personales; no se devuelve en listados. Solo el dueño puede
  obtenerlo. Se rechaza después de entregar. Entrega duplicada con otra clave: 409.
- Sesiones opacas: access token de 30 minutos y refresh rotatorio de 7 días, hashes
  en DB. El cliente guarda ambos en Keychain y nunca en UserDefaults.
- SSE `/api/v1/events`: Bearer, `Last-Event-ID`, eventos filtrados por rol/propiedad,
  heartbeat y resincronización inicial. El cliente reconecta tras cortes.
- Listados limitados a los 200 pedidos más recientes para el MVP; paginación pendiente.
- SQLite en disco local de **un servidor**. No usar una copia por trabajador o un
  archivo en un volumen de red. Para múltiples servidores se deberá evaluar PostgreSQL.
- Administración: alta/edición de platos, visibilidad y ajustes de stock; sin promociones,
  estadísticas, pagos reales ni gestión de instituciones.
- Antes de publicar: cuentas reales, límites de intentos de login, auditoría operativa,
  estrategia de backups, alojamiento HTTPS y pruebas físicas de accesibilidad/cámara.

## Panel de administración nativo

La cuenta admin dispone de una pestaña **Admin** con accesos a Caja y cocina,
catálogo/inventario e historial de comandas con búsqueda por número, cliente o fecha
y filtro de estado. El historial muestra los últimos 200 pedidos.

`GET /api/v1/admin/statistics?period=today|week|month|all` requiere rol admin.
Calcula sobre toda la base, por fecha de creación en Chile: recaudación simulada,
ticket promedio, entregados, tasa de entrega, unidades, estados, ingresos por categoría
y ranking de productos. Solo las comandas entregadas cuentan como ventas. Los precios
provienen del detalle histórico del pedido; la categoría corresponde a la clasificación
actual del producto. Las órdenes creadas por pruebas técnicas también se incluyen.

Esta ampliación recupera la analítica y navegación operativa de Kivy. Promociones,
cancelaciones con devolución de stock y venta directa de mesón aún están pendientes.

## Interfaz de referencia Kivy adaptada a iOS (27-11-2026)

- Identidad PRONTO CASINO UCT, cabecera azul con Salir y pestañas Menús/Reservas/Caja/Admin según rol. Login institucional de demostración y acceso invitado con sesión individual (no es SSO de UCT).
- Catálogo compacto sin fotografías, categorías, filtro Ofertas, precio anterior y precio especial, disponibilidad y carrito fijo con Vaciar/Reservar Comanda.
- Liquid Glass nativo en botones y carrito en iOS 26 o posterior; superficies legibles para contenido, colores adaptativos, Safe Area y tipografía dinámica.
- Admin: Platos e Historial y Ventas; creación/edición de descripción, ingredientes, categoría, precio, oferta e inventario. Eliminar oculta el plato y conserva pedidos históricos; puede reactivarse desde Editar.
- Resumen de ventas entregadas: recaudación simulada, promedio, mediana, desviación estándar poblacional, tasa de entrega, unidades, categorías y ranking. Historial con búsqueda por comanda/cliente/plato y filtros de estado. Acceso directo a Caja.
- Ofertas calculadas en la transacción del servidor. Los pedidos guardan el precio aplicado y no cambian si después se modifica la oferta. No se alteran automáticamente precios ni stock del catálogo existente.
- Esquema SQLite versión 2: columnas offer_price y offer_label. Copia local anterior a la migración en backend/var/pronto-before-glass.sqlite3 (ignorada por Git).
- GET de productos devuelve las ofertas. POST /api/v1/auth/guest crea una sesión individual de invitado. POST/PATCH de productos permiten offer_price y offer_label; null desactiva offer_price.

Los pagos continúan siendo simulados; no se han conectado BAES, Webpay ni autenticación institucional real. La búsqueda de historial muestra las últimas 200 comandas; las métricas consultan todo el período elegido. El flujo de preparación/listo/entrega conserva las validaciones del servidor.

### Ajustes visuales del 28-11-2026

Carrito pasa a una pestaña junto a Menús/Reservas para clientes e invitados, con badge de cantidad, Vaciar y confirmación seguida del detalle QR. Se elimina el panel superpuesto del catálogo. Fondo gris claro neutro en modo claro y gris adaptado en oscuro. Botones prominentes con texto blanco explícito; iconos estándar banknote.fill para Caja y person.crop.circle.fill para Admin. La imagen aportada por el usuario se incorpora sin rediseño como AppIcon y ProntoLogo (ingreso y cabecera).

### Entrega con QR y anulación — 28-11-2026

- En Caja y en el detalle de cualquier comanda, confirmar entrega exige un escaneo por cámara. Se eliminó la entrada manual del código de retiro. Abrir el pedido desde la lista permite consultar y avanzar cocina, pero no entregar sin QR.
- POST `/api/v1/cashier/pickup-verifications` acepta el QR y opcionalmente `order_id` para exigir la comanda abierta. Devuelve el pedido y un token opaco válido durante 120 segundos, ligado al pedido, al usuario y a su sesión. Solo verifica pedidos `ready`.
- POST `/api/v1/cashier/orders/{oid}/deliver` requiere ahora `verification_token` y `Idempotency-Key`. La validación se consume en la misma transacción que la entrega; rechaza QR equivocado, vencido, reutilizado y de otra sesión. El servidor verifica la posesión del QR y la autorización; la captura óptica se exige en el cliente oficial, no se atestigua por hardware en la API.
- POST `/api/v1/cashier/orders/{oid}/cancel` requiere rol cajero/admin, `reason` (3–500 caracteres) e idempotencia. Solo acepta pedidos `ready` o `delivered`, cambia a `cancelled` y registra una única devolución **simulada**, motivo, actor, estado anterior y fecha. Conserva el pedido, pago e historial; no repone automáticamente alimentos preparados/devueltos al stock.
- Las comandas anuladas desaparecen de la cola activa y no pueden volver a entregarse ni mostrar un QR vigente. El cambio se publica por SSE al cliente. Caja incorpora Entregados/Anulados; Admin añade filtro Anulados y métricas de devoluciones. La recaudación y ranking excluyen anulaciones; el filtro temporal sigue siendo la fecha de creación del pedido, también para devoluciones.
- SQLite versión 3 amplía los estados de orders y añade pickup_verifications/cancellations. Migración transaccional con verificación de claves foráneas, preservando todos los pedidos y relaciones existentes.
- Correo y contraseña inician vacíos. Los accesos demo solo rellenan los campos al pulsarlos explícitamente. Una sesión válida en Keychain sigue restaurándose automáticamente.
- Apertura de marca de 1,4 segundos, logo con escala/desplazamiento y fundido al contenido. No espera a la red. Con Reducir movimiento se usa una transición breve sin desplazamiento; no se repite al regresar del segundo plano.

### Billetera y pagos ficticios — 28-11-2026

- Nueva pestaña Billetera para estudiantes e invitados, acceso también desde Carrito. Saldo de cuenta, tarjetas activas/eliminadas, recarga e historial de los últimos 100 movimientos. Todos los importes son pesos chilenos enteros y están etiquetados como demostración.
- Primera consulta de billetera: $5.000 de cuenta y una tarjeta demo de $10.000 por usuario. Se conceden una sola vez; iniciar sesión/reiniciar la API no restaura fondos ni tarjetas eliminadas. Un nuevo invitado es otro usuario y recibe su propia billetera.
- Agregar tarjeta genera un identificador ficticio y cuatro dígitos; cada nueva tarjeta demo comienza con $10.000. No se solicitan ni almacenan PAN/CVV ni se integra una pasarela. Eliminar archiva la tarjeta; conserva su saldo y recibe devoluciones, pero no permite nuevas compras o recargas.
- GET `/api/v1/wallet`: saldos, tarjetas y movimientos del usuario autenticado.
- POST `/api/v1/wallet/cards`: `{name}` + Idempotency-Key. DELETE `/api/v1/wallet/cards/{id}` archiva únicamente tarjetas propias.
- POST `/api/v1/wallet/top-ups`: `{card_id,amount}` + Idempotency-Key. Débito de tarjeta y abono de cuenta en una única transacción. Rechaza saldos insuficientes, tarjetas ajenas/eliminadas, importes no enteros o fuera de 1–1.000.000.
- POST `/api/v1/orders` exige `payment_method: wallet|card` y `card_id` solo para tarjeta. Ya no admite el método libre `simulated` para pedidos nuevos. Saldo, inventario, pedido, pago y movimientos se registran atómicamente: cualquier error revierte todo. El precio lo calcula el servidor. Los reintentos conservan la clave de idempotencia mientras no cambien carrito/medio.
- La respuesta payment mantiene method=simulated e is_simulated=true; añade source, card_id y source_label. Los pedidos anteriores se migran a source=legacy sin alterar su importe.
- Anular devuelve una sola vez al medio de origen, aunque la tarjeta esté archivada. Un pedido legacy nunca debitó billetera: su anulación no crea saldo. Los eventos wallet.updated actualizan los saldos en clientes conectados por SSE.
- SQLite v4: wallets, demo_cards, wallet_transfers, wallet_movements y wallet_operations; nuevas columnas de payments. El historial guarda movimientos de compra, recarga, devolución y saldo inicial. Una recarga genera un cargo y un abono enlazados, cuya suma es cero.
- Confirmación visual: Procesando → Pago listo/Saldo añadido solo después de la respuesta del servidor. Los errores muestran saldo insuficiente u otra causa; una interrupción de red pide reintentar con los mismos datos y no afirma un rechazo sin conocer el resultado. Animaciones adaptadas a Reducir movimiento.

### Red Compartir Internet — 28-11-2026

Mac verificado en en0 con IP 172.20.10.3 y puerta de enlace 172.20.10.1. URL de pruebas: https://172.20.10.3:8443. El servidor escucha en 0.0.0.0:8443. Se renovó solo el certificado servidor, conservando la CA original, con SAN para localhost, 127.0.0.1, 172.20.10.3, 192.168.1.14 y MacBook-Air-de-yeremi.local. curl a /health por la nueva IP, con validación de CA, responde correctamente desde el Mac.

La IP puede cambiar al reconectar el hotspot; comprobarla antes de presentar. No es necesario recompilar para cambiarla: Configurar servidor en el ingreso, o icono de red de la cabecera con sesión iniciada. Guardar una URL diferente cierra la sesión local y vacía el carrito pendiente, conservando pedidos y saldos del servidor. Iniciar sesión nuevamente. Cada dispositivo tiene su propia configuración. Comprobar desde Safari del iPhone la URL /health para verificar alcance de red.
