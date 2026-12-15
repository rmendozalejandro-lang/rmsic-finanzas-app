# Tralixia Intelligence — Fase 1 (piloto)
Fecha: 2026-12-15. Alcance: seguimiento macroeconómico mensual, sin contabilización ni proyecciones automáticas.

## Funcionalidad
- Ruta privada `/intelligence`, menú Financiero; reutiliza la empresa activa y sus permisos.
- Diez series definidas en el catálogo. Cada captura manual exige mes cerrado, unidad y definición fijas, fecha de publicación y referencia. Enlace a la institución oficial; no se prellenan cifras ficticias. La captura es una transcripción, no un dato verificado automáticamente.
- Cobertura mensual, comparación con mes calendario anterior (puntos porcentuales para tasas/variaciones, porcentaje relativo para precios), doce meses de histórico y versiones de cada observación. Una corrección añade una fila.
- Cada empresa mantiene su propio registro; el origen macro es común, pero no se comparte todavía el almacenamiento ni la edición. Un futuro colector central podrá sustituir la captura manual sin mezclar datos privados.

## Permisos y migración
| Rol con módulo Financiero habilitado y membresía activa | Lectura | Registro |
|---|---|---|
| admin, administracion_financiera, finanzas | Sí | Sí |
| gerencia | Sí | No |
| resto / sin membresía / módulo deshabilitado | No | No |

La propuesta SQL está deliberadamente en `supabase/proposed-migrations/intelligence_macro_v1.sql`, fuera del directorio aplicado por herramientas de migración. **No ejecutar en producción**. En una instancia independiente autorizada, validar las columnas, FKs y políticas de `usuario_empresas`, `empresa_modulos` y `empresas`. Tras aprobación, usar la CLI Supabase para generar la migración versionada y aplicar únicamente en desarrollo. Los permisos por columna impiden falsificar creador/fecha e impiden actualizar o borrar versiones. Las políticas consultan membresías bajo sus permisos existentes; verificar que roles autorizados puedan leer su propia relación y módulos.

## Fuentes y automatización posterior
- Banco Central: https://si3.bcentral.cl/estadisticas/Principal1/Web_Services/documentacion.html (BDE REST, requiere token). Validar identificadores exactos, frecuencia, unidades y códigos de estado antes de programar la descarga. Para TPM el ejemplo oficial usa F022.TPM.TIN.D001.NO.Z.D. El token debe permanecer en backend; nunca incorporarlo al cliente, repositorio o logs.
- IPC: https://www.ine.gob.cl/estadisticas-por-tema/precios-e-inflacion/indice-de-precios-al-consumidor
- Empleo: https://www.ine.gob.cl/estadisticas-por-tema/mercado-laboral/ocupacion-y-desocupacion (trimestre móvil terminado en el mes).
- Tasas comerciales: https://www.bcentral.cl/areas/estadisticas/tasas-de-interes
- CNE: https://www.cne.cl/estadisticas/hidrocarburo/ (diésel RM, precio mensual regional).
- Expectativas: https://www.bcentral.cl/es/areas/encuestas-economicas (mediana inflación a 12 meses).
- Datos mensuales pueden publicarse con rezago y revisarse. No inferir tasas comerciales a partir de TPM. Las expectativas son encuesta, no dato realizado.

## Pruebas y liberación
Ejecutar `node --experimental-strip-types --test tests/intelligence.test.mjs` (Node 22.13+). Validar en la copia de desarrollo con dependencias instaladas `npm run build` y lint de archivos cambiados.
Prueba de integración RLS requerida antes de liberar: con dos empresas A/B y usuarios diferentes, comprobar lectura e inserción A para administrador/finanzas, gerencia solo lectura, denegación de B por usuario A, denegación de usuario inactivo, cobranzas, técnico y empresa cuyo financiero está deshabilitado, denegación de anon, update/delete y columnas de auditoría; comprobar que un nuevo registro conserva el anterior. Verificar también cambio de empresa mientras se carga historial, mes sin registros, error de esquema no instalado, fechas fuera de rango y registro de corrección.
No se han aplicado cambios a ninguna instancia; no hay credenciales, datos reales cargados ni programación de descargas. El PR debe permanecer borrador y no fusionarse sin aprobación.
