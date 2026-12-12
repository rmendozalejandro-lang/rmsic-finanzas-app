# Tralixia Bridge — aplicación iOS de laboratorio

**Estado (12-12-2026):** prototipo de código, **sin compilación en Xcode ni instalación en iPhone**. No está conectado a los Ray-Ban Meta, no accede al micrófono de los lentes ni tiene permiso para escribir eventos técnicos.

## Qué se ha incorporado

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
