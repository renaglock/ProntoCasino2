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
