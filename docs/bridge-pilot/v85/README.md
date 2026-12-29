# V85 — latencia local del piloto de texto
Base validada físicamente: V84 d9d7234f1eb0c7ca0ad84b28a24c3d8d245a7dcd.
El 29/12/2026 el operador confirmó respuesta correcta y continuidad con pantalla bloqueada; primeras respuestas 29,35 s y 30,80 s. Segunda medición: primer texto 1,57 s, cierre 3,55 s, consulta 7,30 s, síntesis 0,02 s; diferencia aproximada de 19,93 s distribuida en lectura, confirmación y transiciones (no medida separadamente en V84).

## Cambio aislado
- Solo V85 piloto texto OT 71: pausa natural 2400 ms (conserva selección explícita paciente), comando exacto Nueva consulta 1200 ms, Enviar consulta / Sí autorizo 1800 ms. Comandos ambiguos mantienen tiempo base. Los parciales solo programan el cierre; únicamente el resultado final, estado correcto, pendiente vigente y alcance autorizado permiten el envío.
- Lectura completa de la pregunta, aviso de intercambio anterior cuando habilitado y confirmación explícita breve. Sin audio externo. Voz técnica conserva ritmo V84; avisos locales usan ritmo estándar. Se conserva separación acústica de 500 ms, vigilancia, expiración y timeout.
- Indicador nuevo Confirmación y transición: desde cierre de pregunta hasta inicio del procesamiento; incluye lectura local, reactivación, respuesta del usuario, cierre de consentimiento y transición. No mide retardo acústico Bluetooth.
- No cambia el servidor, motor OT Viva, producción, dictado, V74/V79, controles de seguridad o Tralixia Intelligence.

## Prueba física
Elegir OT 71 ficticia; consultas abiertas, continuidad opcional, conversación continua, manos libres. Iniciar V85 y bloquear iPhone. Nueva consulta, esperar aviso, pregunta, confirmar con Sí autorizo o Enviar consulta. Repetir preguntas de V84 y comparar mediciones. Verificar integridad de pregunta, contexto y ausencia de envíos sin consentimiento. Objetivo aspiracional 10–15 s; medir sin prometer resultado.
