# Validación del MVP — 27 de noviembre de 2026

## Confirmado

- Compilación SwiftUI para iOS Simulator con Xcode 27.2, arquitecturas arm64 y x86_64.
- Instalación en el simulador iPhone 17 e inicio del proceso `cl.prontocasino.demo`.
- Seis pruebas automatizadas del backend aprobadas: flujo de entrega y permisos,
  última unidad concurrente, rollback y validación, renovación/revocación de sesión,
  persistencia, administración y reintentos concurrentes sin duplicados.
- Prueba por HTTPS con validación de CA local aprobada: dos clientes independientes
  (estudiante y cajero), pedido, resolución de QR, entrega y evento SSE al estudiante.
- Kivy y sus datos originales permanecen intactos. La API usa su propia DB demo.

- Compilación firmada e instalación en iPhone 17 con iOS 27.2.1 mediante Personal Team.
- Login, catálogo, pedidos y conexión SSE por HTTPS confirmados desde el iPhone en los logs.
- El usuario confirmó el funcionamiento de la app en el dispositivo.

## Pendiente

- La prueba XCTest del flujo visual no está aprobada. El runtime iOS 27.2 agotó el
  tiempo de espera en `loading Accessibility` antes de ejecutar los pasos de la prueba.
  Se reinició el simulador sin borrar datos; no se modificaron frameworks de Apple.
- La transición de preparación desde
  la interfaz de caja no se verificó por separado de la prueba mediante API.
- Las tarjetas admiten fotos HTTPS, pero el catálogo original no aporta fotografías;
  se muestran marcadores explícitos hasta disponer de imágenes.

## Repetir la prueba visual

Con el backend activo y la CA confiable en el simulador:

```bash
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
xcodebuild -project ios/ProntoCasino.xcodeproj -scheme ProntoCasino \
  -destination 'platform=iOS Simulator,id=26AA62F8-BBF4-431D-969A-BFECDC538961' \
  -derivedDataPath ios/build -parallel-testing-enabled NO test
```

La prueba exige un pedido recién creado y su código QR; no basta con que exista un
pedido antiguo. Los resultados de Xcode se guardan en `ios/build/Logs/Test/`.

## Prueba guiada en iPhone — comanda #103

Realizada el 27 de noviembre de 2026 con un Café de Grano.

- El usuario creó el pedido desde el iPhone con la cuenta de estudiante.
- Las acciones de cajero se ejecutaron por la API HTTPS desde el Mac.
- El usuario confirmó cada actualización automática, sin refrescar manualmente:
  pendiente → en preparación → listo para retirar → entregado.
- El QR permaneció visible mientras el pedido estaba listo y desapareció al entregar,
  confirmado por el usuario.
- La API resolvió el código antes de entregar y devolvió HTTP 409 al reutilizarlo después.
- Obtener nuevamente el QR del pedido entregado también devolvió HTTP 409.

Resultado: flujo de estados y actualización en vivo del cliente SwiftUI aprobado
en iPhone físico. Esta prueba no valida la lectura óptica de cámara ni la interfaz
de caja en un segundo dispositivo.

## Escaneo de QR en iPhone — pedido #101

El 27 de noviembre de 2026, el usuario confirmó que pudo escanear el pedido #101
y que funcionó sin problemas. Lectura óptica y apertura del pedido: aprobadas por
confirmación del usuario. No se infiere de este resultado que haya completado la
entrega desde la interfaz de caja.

## Entrega y reescaneo desde Caja — pedido #101

El 27 de noviembre de 2026, tras solicitar confirmar la entrega desde Caja y
volver a escanear el mismo QR para comprobar su rechazo, el usuario respondió
«listo». Se registra la prueba como completada según su confirmación; no hubo
observación directa de la pantalla ni captura del mensaje de rechazo.

## Recuperación de sesión en iPhone

El 27 de noviembre de 2026, el usuario confirmó que, tras cerrar completamente
la app y volver a abrirla, accede sin iniciar sesión otra vez y ve los pedidos
actualizados. Prueba manual aprobada según su confirmación. Esto no verifica
por separado la renovación de un token vencido ni una interrupción de red.

## Reconexión tras pérdida de Wi-Fi

El 27 de noviembre de 2026, el usuario confirmó que la prueba de apagar Wi-Fi,
actualizar Pedidos y reactivar Wi-Fi funcionó sin problemas. Según su confirmación,
la app recuperó la conexión en vivo sin solicitar nuevamente el inicio de sesión.
Prueba manual aprobada; no se probó enviar pedidos durante el corte.

## Texto grande (Dynamic Type)

El 27 de noviembre de 2026, el usuario confirmó que Menú, Carrito, Pedidos y
Cuenta siguen siendo legibles y utilizables al aumentar el tamaño del texto en
Accesibilidad. Prueba manual aprobada para el tamaño elegido; no se registró
el nivel exacto ni se verificaron todos los tamaños posibles.

## Apariencia y pausa de pruebas guiadas

El 27 de noviembre de 2026, el usuario confirmó que modo claro y oscuro se ven
correctamente y solicitó pausar las pruebas para priorizar funciones de la app original.
Se inicia la ampliación de administración, estadísticas y acceso a caja.

## QR obligatorio, anulaciones e ingreso — 28-11-2026

- Compilación iOS firmada: BUILD SUCCEEDED; instalada en el iPhone 17.
- 13 pruebas de backend aprobadas. Incluyen rechazo de entrega sin verificación QR, QR incorrecto, otra sesión/usuario/comanda, caducidad y reutilización; anulación de listo/entregado, permisos y motivo obligatorio; idempotencia y carreras entre entrega/anulación; migración de esquema v2 a v3 conservando relaciones.
- Migración de la DB local verificada mediante comparación de todas las filas de las diez tablas existentes: se conservan los 10 pedidos y demás datos. integrity_check y foreign_key_check correctos. Respaldo local antes-qr-anulaciones-20261128-141700.sqlite3, en backend/var/checkpoints (ignorado por Git).
- Servidor HTTPS reiniciado. Comprobación con CA válida y sesión de admin: salud, historial, cola activa y estadísticas correctos, sin crear o anular pedidos reales de prueba del usuario.
- UI: campos de acceso vacíos, escáner obligatorio en entrega, formulario de anulación y animación de inicio implementados y compilados. Falta validación visual/manual de este nuevo flujo en el iPhone. Las pruebas API no acreditan la lectura óptica del nuevo flujo ni la animación.
- XCTest actualizado para ingresar credenciales explícitas y usar las pestañas Menús/Carrito/Reservas; no ejecutado en esta iteración.

## Billetera y pagos demo — 28-11-2026

- Compilación firmada final: BUILD SUCCEEDED. Actualización instalada en iPhone 17 con devicectl.
- 26 pruebas del backend aprobadas, incluidas inicialización única de saldos, tarjetas propias/ajenas/eliminadas, validación de importes, recarga atómica, pago con cuenta/tarjeta, saldo insuficiente sin cambiar stock, reintentos concurrentes y devolución al origen incluso con tarjeta archivada. Anulaciones legacy no generan dinero ficticio nuevo.
- Migración local a SQLite v4 con comparación de todas las columnas preexistentes, integrity_check y foreign_key_check: correctos. Se conservaron los 11 pedidos existentes. Respaldo antes-billetera-20261128-145856.sqlite3 en backend/var/checkpoints.
- Verificación HTTPS con CA confiable: cuenta de estudiante inicial $5.000 y tarjeta demo $10.000; repetir la lectura no reinicia los fondos. No se efectuaron compras/recargas sobre esa cuenta durante esta comprobación.
- Servidor activo y /health correcto tras la instalación. Pendiente verificación visual/manual de Billetera, recarga y animación del pago en el iPhone. XCTest actualizado para continuar desde Pago listo a comanda/QR, no ejecutado en esta iteración.

## Cambio a Compartir Internet — 28-11-2026

- Mac: en0 172.20.10.3, gateway 172.20.10.1. Servidor HTTPS activo en todas las interfaces.
- Certificado servidor renovado incluyendo IP nueva y conservando la CA confiable. curl validado por CA a https://172.20.10.3:8443/health correcto.
- Usuario confirmó desde Safari del iPhone que /health muestra status: ok. Alcance del servidor desde el dispositivo confirmado.
- Configuración de servidor accesible desde login y cabecera; compilación firmada correcta e instalada en iPhone 17. Pendiente que el usuario guarde la nueva URL e ingrese en la app.

## Wi-Fi universitario — 01-12-2026

- Mac verificado: en0 172.16.4.214, puerta de enlace 172.16.0.1.
- Certificado servidor renovado con 172.16.4.214 y los nombres/IP anteriores, conservando la CA original.
- API reiniciada en 0.0.0.0:8443. curl con validación de CA a https://172.16.4.214:8443/health devuelve status: ok desde el Mac.
- Pendiente guardar la nueva URL en cada iPhone y comprobar alcance desde Safari en esa red. La prueba local no demuestra conectividad entre dispositivos del Wi-Fi universitario.

### Diagnóstico de acceso desde iPhone en Wi-Fi universitario

El usuario informó que Safari no logra abrir /health y que el iPhone tiene IP 172.16.3.233. Mac 172.16.4.214/16: ruta directa por en0 al iPhone, tres pings sin respuesta y vecino ARP incompleto. El servidor responde localmente por su IP y HTTPS; firewall de macOS desactivado. La evidencia apunta a aislamiento/filtrado entre clientes o a falta de alcance del teléfono en esa red, no a un fallo exclusivo de la app. No se cambió el firewall ni se desactivó TLS. Se requiere confirmar con TI la comunicación entre equipos o volver al hotspot previamente probado.

### Notas y avisos de comandas (2 de diciembre de 2026)
- Backend: 28 pruebas aprobadas, incluidas nota opcional, máximo de 500 caracteres, permisos, QR e idempotencia con nota.
- Swift: comprobaciones ejecutables en ios/tests/main.swift verifican inicio sin alertas históricas, pedido nuevo, listo, repetición de eventos, persistencia, propiedad y estados terminales.
- Compilación Debug para dispositivo iOS aprobada.
- Nota destacada en lista y detalle, conservada al fallar el pago; se limpia al vaciar/completar el carrito.
- Avisos visuales y sonido con app abierta/conectada; se deduplican por servidor y usuario. El sonido respeta silencio y puede desactivarse/probarse desde Reservas o Caja.
- Pedidos listos permanecen destacados en Menús, Reservas y detalle. No se implementaron push ni avisos con la app cerrada.
- Pendiente: instalar en iPhone (no disponible al comprobar dispositivos) y verificar visualmente y escuchar el aviso entre dos dispositivos.
