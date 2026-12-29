# Bridge v70 — pilot context schema alignment

**Isolated pilot only**: Supabase project tralixia-bridge-pilot (ref epxtdmmggsqwpcmlykoq). Never apply these files to production or a general deployment. This folder is not an automated Supabase migration directory.

Applied migration version 20261216200229, bridge_pilot_v70_read_context_alignment, solely in the pilot. Derived compatibility subset from the existing OT Viva source contract (`app/api/ot/[id]/viva/asistente/route.ts`, existing Viva web page, Bridge context route); the original full schema migration was not located via repository search, so this is explicitly not a full schema clone. No production data or credentials were read or copied.

- Adds read-context columns and tables with case/company foreign keys. All historical observations keep text and human authorship; certainty and validation remain null. Existing active observations have an active lifecycle default; no historical timestamps or client association fabricated.
- New decisions, relations and capability tables have RLS, authenticated SELECT only, no anon grants and no client writes. Existing observation INSERT grant is unchanged and does not include new classification fields.
- AI capability remains false for both pilot companies. No external AI call, no service-role key in Bridge, no production modification.
- `verify_rollback.sql` contains synthetic scoped fixtures; both checks executed successfully using transactions and rollback (authorized evidence, denied cross-company access, assigned-only technician access, normal observation insertion, no new write rights or AI). Do not run against production.
- Counts before/after first verification: 18 original observations, 2 companies; 0 persistent decisions/relations, 0 enabled AI capabilities. Subsequent technician test rolled back as well.
- The v70 client contract tests completed successfully; physical native activation of central assistant remains pending. Integrate central route via verified pilot RLS context and explicitly authorized provider later; never use production environment credentials or silently fall back to an external call.
- Security advisor flags preexisting rls_auto_enable function execute grants and leaked-password protection; review separately before external demos.
