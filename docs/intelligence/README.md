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
Ejecutar `npm run test:intelligence` (Node 22.13+) y `npm run test:intelligence:rls`. Validar en la copia de desarrollo con dependencias instaladas `npm run build` y lint de archivos cambiados.
Prueba de integración RLS requerida antes de liberar: con dos empresas A/B y usuarios diferentes, comprobar lectura e inserción A para administrador/finanzas, gerencia solo lectura, denegación de B por usuario A, denegación de usuario inactivo, cobranzas, técnico y empresa cuyo financiero está deshabilitado, denegación de anon, update/delete y columnas de auditoría; comprobar que un nuevo registro conserva el anterior. Verificar también cambio de empresa mientras se carga historial, mes sin registros, error de esquema no instalado, fechas fuera de rango y registro de corrección.
No se han aplicado cambios a ninguna instancia; no hay credenciales, datos reales cargados ni programación de descargas. El PR debe permanecer borrador y no fusionarse sin aprobación.

## Validación gratuita en PostgreSQL local (PGlite)

`npm ci` y luego `npm run test:intelligence` y `npm run test:intelligence:rls`.
La dependencia PGlite está fijada en devDependencies y ejecuta un motor PostgreSQL embebido en memoria: no requiere Docker, credenciales, servidor ni un proyecto Supabase adicional. El test aplica la propuesta SQL real exclusivamente en esa base efímera y utiliza empresas y usuarios ficticios. Simula auth.uid() y las políticas SELECT de membresía, empresa y módulo observadas para usuarios normales; no usa el servicio Auth/PostgREST real ni reproduce todas las políticas y mecanismos de producción.

La propuesta exige también `empresas.activa = true` tanto en SELECT como en INSERT, y la página filtra empresas activas. Se valida acceso cruzado, lectura de gerencia, escritura financiera, rechazo de empresas/membresías inactivas, módulos deshabilitados, usuarios sin acceso, anonimato, bloqueo de UPDATE/DELETE, campos de auditoría, restricciones de fecha/valor y revocación dinámica. La conservación de registros permanece intacta.

Antes de autorizar una migración remota: examinar permisos reales, validar el flujo Auth/PostgREST y la interfaz con una configuración de prueba que no apunte a producción. Las pruebas embebidas no equivalen a una prueba de integración extremo a extremo de Supabase. No ejecutar la propuesta en producción ni fusionar sin aprobación.

## Integración real Auth/PostgREST: stack local desechable

La prueba opcional `npm run test:intelligence:supabase-local` está preparada para ejecutar la propuesta SQL sin tocar proyectos Supabase remotos. Requiere Node 22.13+, `npm ci` (CLI 2.89.1 fijada por el lockfile), Docker Engine local en ejecución y suficiente espacio/disponibilidad para descargar las imágenes oficiales. No requiere una cuenta ni un plan Supabase adicional. Si hay otro stack utilizando los puertos predeterminados de Supabase, la prueba falla; no lo detiene ni lo reemplaza.

El runner crea una carpeta temporal fuera del repositorio y un `project_id` aleatorio; nunca hace `supabase link`, `db push` ni lee el `.env` del repositorio. Rechaza Docker remoto y URLs del API que no sean loopback en el puerto 54321. No reutiliza contenedores ni volúmenes. Las claves locales solo se leen del `supabase status` de ese stack; no se imprimen ni se guardan. Crea usuarios ficticios mediante Auth real (la clave de servicio se usa solo para crear esos usuarios), inicia sesión y ejecuta las consultas y escrituras vía PostgREST con clientes de usuario ordinarios. Aplica la propuesta real únicamente al contenedor PostgreSQL temporal. Al finalizar ejecuta `supabase stop --no-backup` solo en el proyecto temporal; nunca `--all` y nunca sobre una instancia preexistente.

La fixture representa las tablas y políticas de membresía necesarias del sistema, no las políticas completas de producción. Comprueba Auth, autorización, aislamiento, roles, historial, auditoría, anonimato, restricciones y revocación dinámica. **Pendiente de ejecución de extremo a extremo**: la validación del 16/12/2026 confirmó la sintaxis y el rechazo seguro cuando Docker no está disponible, pero no pudo iniciar el stack real en el entorno de trabajo. No confundir la preparación del runner con pruebas reales aprobadas. No utilizar ni producción ni `tralixia-bridge-pilot` (reservado para Ray-Ban/OT Viva).
