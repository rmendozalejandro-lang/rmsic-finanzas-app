# V75 — explicit local spoken consent for synthetic audio only

V74 was physically validated: Apple rendered the brand as Galaxia and the online transcriber as Galicia in a noisy environment; the central assistant understood the technical question, response was shorter, last reported latency 16.85 s. Raúl explicitly authorized V75 verbal confirmation only for OT 71 fictional audio.

V75 adds a distinct foreground-only trial. Select RMSIC - Piloto / OT 71 with valid auth, enable open questions, and press **Iniciar piloto manos libres · V75**. With the iPhone unlocked, wait for the local listening status. Say exactly **Nueva consulta**, wait for the spoken notice, speak one fictional question in private, then listen to its local Apple transcript preview. Say exactly **Enviar consulta** only after this prompt, or **Descartar consulta**; **Finalizar conversación** stops. After the central reply the app returns to local waiting for another Nueva consulta (not automatically recording a WAV). Brand recognition is not required for these strict local controls.

The controls are processed on-device and are never uploaded or included in the question WAV. Only a separate, exact final Apple result in the confirmation phase authorizes submission; stable partials cause endAudio, not an upload, and a timeout/error/ambiguous result never confirms. Questions are stored in memory only in the explicit question turn (18-second capture ceiling), with separate 45-second expiry. Cancel, scope/session change, inactive screen, Bluetooth loss and app lock invalidate pending data and in-flight work. V75 session is limited to 5 minutes. No background/lock-screen cloud capture, continuous ambient audio upload, mutation commands, real OT audio, automatic resend, or memory of previous answers. V74 manual comparison and regular local/offline observation flows remain available. Backend, daily quota and pilot RLS/fixture checks unchanged.

Test physically:
1. With no pending question, say Enviar consulta: no upload; then Nueva consulta, wait for prompt and dictate a fictional question. Compare Apple/OT Viva transcripts after explicit consent.
2. At confirmation say No enviar consulta or an unrelated phrase; no upload. Say Descartar consulta; confirm no remote attempt. Record again and confirm with exact Enviar consulta.
3. After reply wait for local readiness; repeat Nueva consulta without touching iPhone. Cancel or lock before confirming and verify no upload.
4. Test normal V74 button, offline local capture, existing quota, and error/no-network behavior. Do not dictate real information or third-party speech.
5. Measure query/processing after consent; end-of-question-to-answer includes the preview and local confirmation.
