# Tralixia Bridge — piloto iPhone y Ray-Ban Meta

**Estado:** paquete Swift de comandos y cliente HTTP de OT Viva. Código guardado en GitHub; pruebas locales y compilación en un Mac compatible pendientes. Aún no es una aplicación iOS ni una integración física con los lentes.

## Alcance de esta primera entrega

- Interpreta transcripciones en español que comiencen por `Tralixia` o `Hey Tralixia`.
- `detente` -> detener reproducción.
- `consulta <pregunta>` -> crear intención de consulta a OT Viva.
- `registra <descripción>` -> crear **borrador**, nunca guardar sin confirmación humana.
- Rechaza órdenes incompletas o frases que no empiezan por la invocación.

## Prueba local

```bash
cd mobile/TralixiaBridge
swift test
```

## Conexión con OT Viva preparada

- `BridgeAssistantClient.ask(orderID:question:accessToken:)` consume `POST /api/ot/:id/viva/asistente`. **El servidor registra una respuesta IA en OT Viva para trazabilidad**: no es una operación totalmente de solo lectura.
- `BridgeAssistantClient.speech(orderID:text:accessToken:)` consume `POST /api/ot/:id/viva/voz-respuesta` y obtiene datos de audio; la reproducción todavía necesita la app iOS.
- Ambos endpoints usan el token de sesión del usuario, HTTPS y los permisos ya existentes. No se guarda la clave de servicio en el dispositivo.
- Los comandos `registra` solo crean borradores locales, nunca eventos reales sin revisión y confirmación.

## Reproducción nativa de audio iOS

`BridgeSpeechPlayer` incorpora un primer reproductor basado en `AVAudioSession` y `AVAudioPlayer`:
- Puede reproducir la respuesta de audio descargada por `BridgeAssistantClient.speech`.
- Permite detener la reproducción; una llamada telefónica la interrumpe sin reiniciarla automáticamente.
- Si se desconecta la salida Bluetooth utilizada, detiene la reproducción para no trasladar inesperadamente el audio al altavoz del teléfono.
- Expone la ruta de salida reportada por iOS para pruebas con Ray-Ban Meta.
- Este reproductor **no se ha compilado ni probado aún en un iPhone**; no conecta el SDK de Meta, ni controla el micrófono de los lentes.
- No reemplaza los requisitos de protección auditiva ni autoriza usar audio de los lentes junto a maquinaria con niveles de ruido peligrosos.

## Integración pendiente con hardware y OT Viva

1. Crear una app iOS en Xcode compatible que consuma este paquete.
2. Incorporar la versión oficial de Meta Wearables Device Access Toolkit, validar la disponibilidad para modelo/país y autorización del usuario, y comprobar cuál es la ruta de audio permitida. No suponer que el SDK ofrece acceso libre al micrófono, captura permanente o reproducción automática.
3. Adaptar entrada de voz/transcripciones a `BridgeVoiceCommandParser`; conectar respuestas TTS a una sesión de audio nativa respetando Bluetooth, llamadas y permisos de iOS.
4. Autenticar con Supabase mediante una sesión del usuario; nunca insertar service_role en el dispositivo.
5. Consultar OT Viva con endpoints autorizados existentes. Los borradores de eventos necesitan revisión y confirmación explícita antes de crear registros.
6. Probar en terreno con una OT de prueba, registrando fallos de conectividad y tiempos de respuesta. No habilitar cambios sobre OT reales durante estas pruebas.

## Seguridad y trazabilidad

Este paquete no tiene acceso a la base de datos, no realiza acciones sobre máquinas y no altera OT existentes. Su salida es una intención local que la aplicación debe procesar según permisos y autorizaciones.
