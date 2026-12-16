# Tralixia Bridge — aplicación iOS de laboratorio

**Estado inicial histórico (12-12-2026):** prototipo de código, **sin compilación en Xcode ni instalación en iPhone**. No está conectado a los Ray-Ban Meta, no accede al micrófono de los lentes ni tiene permiso para escribir eventos técnicos.

## Incremento 70 — verificación de integración central (sin IA)

- En el piloto, «Verificar asistente» o «Resumen técnico» usa `BridgeAssistantClient.validatePilotContext` y el endpoint de contexto autenticado con `validar_asistente=1`. No va al proveedor externo, no genera una respuesta técnica ni escribe registros.
- El backend comparte exactamente las consultas de lectura del asistente de OT Viva mediante `loadVivaAssistantCaseData`. El endpoint piloto conserva la lista de OT permitidas, comprueba que la capacidad IA siga desactivada, exige que todas las lecturas del caso estén disponibles y devuelve solamente identificadores de alcance, recuentos y confirmación de que no invocó IA. La respuesta no se utiliza si cambian usuario/empresa/OT/sesión durante la consulta.
- Los recuentos describen filas visibles en la muestra (hasta 30 eventos, no toda la historia). No son diagnósticos. No hay motor de asistencia técnica adicional activado en el flujo de voz; los comandos de lectura y observaciones anteriores se conservan.
- El siguiente paso será habilitar un proveedor únicamente con autorización y aislamiento de entorno, tras comprobar esta ruta en iPhone.

## Preparación incremento 70 — integración del asistente central

- Reutilización de `BridgeAssistantClient.ask` y contrato real `POST /api/ot/{id}/viva/asistente`; `askAuthorized` verifica que la empresa y caso devueltos correspondan al contexto autorizado y que exista identificador de trazabilidad UUID. Esto complementa, no reemplaza, los controles del servidor.
- Pruebas de transporte sin red mediante URLProtocol: contrato HTTP, contexto válido, rechazo de empresa/caso/evento incompatible, 401, 403 y 503. Las respuestas son explícitamente ficticias y nunca se usan en la app instalada.
- Preparación solamente: no se conecta el flujo de voz al endpoint central aún, porque su ruta existente usa variables de servidor generales y un proveedor de IA. El piloto tiene un esquema reducido: faltan `asistente_decisiones`, `asistente_evento_relaciones`, `empresa_capacidades` y columnas centrales de evidencia. Antes de activar, alinear exclusivamente el esquema del piloto con aprobación, revalidar empresa/rol/OT y probar con RLS, sin datos de producción ni proveedor externo. No se crea otro motor de asistencia.
- Se conserva el flujo de observaciones, dictado, sincronización y manos libres existente. No modifica la producción.

## Incremento 69 — consulta técnica contextual de solo lectura

- Comandos: «Resumen técnico» / «¿Qué sabemos hasta ahora de esta falla?», «Consultar hechos», «Consultar mediciones», «Consultar hipótesis», «Consultar decisiones», «Consultar pendientes». El asistente es determinista: no utiliza IA externa, no genera diagnósticos y no modifica registros.
- Consulta autenticada del caso vinculado a la OT seleccionada, limitada a 30 eventos activos recientes y hasta 200 decisiones de esos eventos; usa el cliente con RLS y la configuración del piloto existente. La ampliación es optativa: las consultas normales de v68 mantienen su contrato. Si no se puede consultar la ampliación o las decisiones, informa la falta de acceso/datos sin deducir ausencias.
- Los hechos corresponden a eventos humanos con clasificación y certeza adecuadas; mediciones requieren tipo y certeza estructurados. Las observaciones libres no se transforman en hechos verificados, mediciones o causas. Las respuestas de IA se excluyen.
- Solo se informa confirmación/descarte de una hipótesis cuando exista una decisión humana estructurada del técnico más reciente identificable. Un texto libre no confirma una hipótesis. Conflictos temporales o datos faltantes producen estado no verificable. La muestra limitada no representa toda la historia.
- Pendientes: no existe una señal estructurada de tarea abierta en el contexto actual. Se presentan únicamente declaraciones humanas explícitas al inicio del registro (por ejemplo «Pendiente: ...»), sin afirmar que sigan vigentes. Una prueba realizada no se convierte en pendiente. No se proponen acciones operativas ni maniobras.
- Prueba iPhone: consultar resumen, mediciones, hipótesis y pendientes en la OT ficticia; comprobar que no se inventan datos, que una consulta no escribe eventos y que otra empresa/OT no hereda el contexto. Repetir pruebas de lectura, ritmo y sincronización offline de v68. Ningún cambio en manos libres manual.

## Incremento 68 — ritmo adaptativo y métricas de voz

- Interruptor «Ritmo adaptativo», activo inicialmente; los comandos completos y de solo lectura (siguiente, anterior, repetir, última observación, etc.) esperan 1,2 s desde el último resultado parcial. Algunas consultas técnicas conocidas esperan 1,8 s. Instrucciones desconocidas, incompletas, confirmaciones, selección de OT y otros cambios mantienen el ritmo base manual.
- El dictado técnico nunca usa el umbral corto: conserva 3,5–6 s para segmentar pausas, sin cambiar el límite de captura ni la confirmación humana. Los comandos de finalización conservan el comportamiento de v67. Las pausas son heurísticas de texto estable, no una detección acústica exacta de silencio.
- Las lecturas consultan directamente el endpoint de contexto detallado, que valida autorización, empresa, OT y caso. El cliente verifica usuario, empresa, OT, sesión de acceso y contexto antes de responder. No se cachean textos ni se cambia el servidor.
- Diagnóstico local de la última respuesta: escucha a primer texto (incluye espera del usuario), último texto a cierre, consulta/procesamiento del comando, solicitud de síntesis a callback de inicio y último texto a inicio de síntesis. No mide latencia acústica Bluetooth ni la primera sílaba real. No persiste ni transmite métricas, texto o identificadores. Se limpia al bloquear el acceso.
- Prueba física: activar ritmo adaptativo, medir siguiente/anterior/repetir y comparar con desactivado. Dictar una observación con pausas y comprobar que no se pierde contenido. Confirmar, probar cola offline y reconexión; comprobar que los permisos y las lecturas permanecen aislados. Manos libres sigue siendo manual.

## Incremento 67 — lectura por turnos y texto técnico

- «Leer observaciones» / «¿Cuáles son las últimas observaciones?» abre una lectura de las observaciones disponibles en la respuesta reciente de OT Viva, desde la más reciente. El endpoint existente devuelve como máximo diez eventos recientes (no el historial completo).
- «Última observación» lee solo la más reciente. «Siguiente», «anterior», «repetir» y «detener lectura» funcionan entre respuestas. El reconocimiento no permanece abierto mientras el asistente habla; para detener inmediatamente el audio, utilizar Detener mensaje en la app.
- Se guardan solamente los UUID de los elementos en memoria durante la lectura. Cada navegación vuelve a consultar el contexto autenticado de la empresa, OT y caso. Si cambia el contexto o desaparece el evento, se invalida la lectura; no se reutilizan textos cacheados.
- La respuesta usa texto depurado si existe, con una limpieza conservadora del comando al final; si no, el original. No se modifica el histórico. En dictados nuevos se conserva el original y se elimina del texto técnico el comando de control terminal; una confirmación escuchada dentro del dictado no implica consentimiento automático. Para eliminar ambigüedades, usar «Tralixia, finalizar observación» como control explícito.
- Los pendientes confirmados en v66 se envían con su contenido y UUID originales, sin reescritura ni migración. Manos libres sigue manual.
- Prueba en iPhone: grabar un texto con «finalizar observación» terminal, confirmar, pedir lectura, comprobar numeración y navegar. Repetir la prueba offline de v66 con dos confirmaciones, reconexión durante un tercer dictado y consulta sin duplicados; comprobar que cambiar OT invalida la lectura.

## Incremento 66 — sincronización de observaciones confirmadas

- Solo piloto Preview existente; sin migraciones, sin credenciales persistidas ni cambios de producción.
- La cola local de la versión 65 conserva UUID, usuario, empresa, OT, caso, sesión y textos originales. Se revisa aproximadamente cada 30 segundos mientras la aplicación está activa o durante la conversación manos libres autorizada que iOS mantiene en ejecución.
- Cada envío consulta el contexto con el token vigente y valida usuario, empresa, OT y caso. El servidor verifica la sesión original y permite repetir un UUID ya guardado aunque la sesión haya cerrado; una inserción nueva en sesión cerrada se rechaza. No se reasigna el pendiente.
- Solo se retira un archivo tras respuesta HTTP 200/201 con `guardado: true` y el UUID exacto. Si se pierde la respuesta, se reintenta con el mismo UUID.
- Sin token o con sesión vencida se conserva la cola. Hace falta iniciar sesión de nuevo; Face ID no sustituye el token. Si no hay autorización sobre un pendiente, queda protegido.
- El aviso de sincronización se añade a una respuesta normal cuando no se dicta, o se reproduce cuando el micrófono está inactivo; el modo manos libres no se activa automáticamente.
- El botón de reintento adelanta la próxima revisión; no cambia de empresa, OT ni recupera texto en el dictado actual.

### Pruebas de aceptación en iPhone (solo datos ficticios)

1. Iniciar sesión en piloto, seleccionar OT con sesión activa y comenzar escucha manual.
2. Confirmar una observación sin red después de validar la OT. Confirmar otra; la primera debe conservarse.
3. Recuperar internet sin cerrar sesión. Esperar el ciclo de reintento; verificar dos registros únicos en OT Viva y el aviso hablado al terminar el dictado o en la siguiente respuesta.
4. Interrumpir con llamada, recuperar acceso local y confirmar sin red. Al volver a internet, la cola no se envía hasta iniciar sesión nuevamente.
5. Si se revoca acceso a una OT o termina su sesión antes del primer envío, comprobar que el pendiente no se reasigna ni se pierde. Repetir la solicitud con el mismo UUID ya guardado debe producir un único evento.
6. Verificar que el interruptor manos libres sigue siendo manual y que una observación sin confirmar nunca se sincroniza.

## Qué se ha incorporado (estado inicial)

- Punto de entrada iOS SwiftUI: `TralixiaBridgeApp.swift`.
- Registro de la aplicación con Meta AI, retorno mediante URL y observación de estado: `BridgeHomeView.swift`.
- Prueba de audio sintetizado **localmente en el iPhone** (no usa OT Viva ni los lentes directamente).
- Configuración base Meta DAT en `Info.plist`, URL scheme `tralixiabridge://`, Bluetooth LE.
- Proyecto `project.yml` para generar con **XcodeGen** y Meta DAT iOS 1.1.1.
- Biblioteca `../TralixiaBridge/Sources`: parser de comandos, cliente autorizado de OT Viva y reproductor MP3 nativo.

## Compilación posterior (requiere Mac compatible)

Requisitos oficiales según SDK de Meta: **Xcode 26.4+, Swift 6.3+, iOS 17.2+**. Los MacBook Air 2017 con Monterey 12 no satisfacen el Xcode actual.

1. Instalar Xcode compatible y XcodeGen en un Mac compatible.
2. Revisar `project.yml` con el desarrollador iOS: firma, identidad y versión disponible de Meta DAT antes de generar proyecto.
3. En `mobile/TralixiaBridgeApp` ejecutar `xcodegen generate`.
4. Abrir `TralixiaBridge.xcodeproj`, resolver Swift Package `MWDATCore`, compilar y corregir los errores del entorno real.
5. En el modo desarrollador Meta, `MetaAppID` puede quedar sin configurar. **No subir credenciales ni token Meta al repositorio**. Para distribución futura, obtener App ID, Client Token y Apple Team ID reales.
6. Instalar en un iPhone autorizado para pruebas. Iniciar la app y autorizar registro en Meta AI. El modo desarrollador de los lentes por sí solo **no registra nuestra app**.
7. Probar botón de audio, ruta de salida reportada por iOS y desconexión. Esta pantalla inicial usa `AVSpeechSynthesizer`; no demuestra streaming del micrófono de los lentes.

## Separación de etapas

**A: Registro** de esta app ante Meta AI y audio local con iPhone. Sin acceso a OT.

**B: Comprobación** de sesión DAT y permisos explícitos. La captura, micrófono y comandos manos libres requieren integración adicional con APIs compatibles y revisión de disponibilidad.

**C: OT Viva**: inicio de sesión y OT de prueba autenticadas, respuesta escrita, reproducción TTS y trazabilidad. La API existente de `asistente` registra respuesta IA: usar únicamente una OT ficticia/aislada.

**D: Confirmación humana** antes de crear eventos de mantenimiento o alterar datos; no registrar actividades automáticamente por dictado.

## Límites y seguridad

No usar en maniobras de riesgo; los lentes no sustituyen EPP auditivo. Ninguna función de cámara ni grabación está habilitada. La configuración empresarial de Meta ya creada en el portal **no equivale** a disponer de una compilación iOS.

**Fuentes:** [Meta SDK iOS](https://github.com/meta/meta-wearables-dat-ios), [guía de inicio](https://github.com/meta/meta-wearables-dat-ios/blob/main/plugins/mwdat-ios/skills/getting-started/SKILL.md).
