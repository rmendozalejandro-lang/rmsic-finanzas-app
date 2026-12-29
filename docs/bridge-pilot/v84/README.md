# V84 — texto manos libres, OT 71 ficticia
Base V83: deb31f49b2ca1a40c6e0ddd8cfc10e7a2f4c3ab8. PR #99, rama piloto.
Motivo: con pantalla bloqueada, el usuario pudo conversar pero una pregunta natural completamente transcrita ("si deberíamos realizar otro tipo de medición") quedó sin respuesta. No se ha establecido una causa definitiva.

## Alcance
- Nuevo botón opcional V84, reutiliza reconocimiento Apple en dispositivo, control V79, síntesis Bluetooth, transportes y motor central V83. Sin WAV ni llamada de transcripción en este modo.
- Solo fixture OT 71; cada consulta requiere inicio voluntario, lectura del texto y confirmación final local o botón. Contexto previo opcional (un intercambio), no persistente.
- Los controles no se envían; se conserva la pregunta literal, sin requerir la palabra Tralixia ni clasificarla como intención predefinida. El servidor conserva validación RLS, capacidad, fixture y cuota existentes.
- El modo audio V74/V79 permanece desbloqueado únicamente. V84 reutiliza manos libres y conversación continua; interrupción de audio cancela y bloquea el acceso. Sin reintentos automáticos. Pendiente expira a los 45 s; sesión del piloto hasta 5 min; watchdog 35 s. No modifica OT productivas ni Tralixia Intelligence.

## Prueba física pendiente
1. Seleccionar OT 71 ficticia, habilitar consultas abiertas, conversación continua y manos libres con pantalla bloqueada.
2. Opcional: continuidad de conversación ficticia. Iniciar piloto texto manos libres V84 con iPhone desbloqueado. Bloquear pantalla.
3. Decir "Nueva consulta", esperar aviso, preguntar "¿Qué mediciones tenemos registradas?", escuchar texto y decir "Sí, autorizo" o "Enviar consulta".
4. Repetir sin desbloquear: "Nueva consulta", "¿Deberíamos realizar otro tipo de medición?", confirmar. Verificar que se recibe respuesta y vuelve a espera. No usar datos reales ni voces de terceros.
5. Probar descartar, finalizar e interrupción de llamada. Registrar tiempos y si el reconocimiento/confirmación/reanudación fallan.
