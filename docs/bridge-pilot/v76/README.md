# V76 — bounded audio pilot response and recovery

Baseline: V74 physical validation; V75 commit bc2624b9572862093c6d2097487745f0a37e6ece CI success (run 50196335952), physical validation pending. Plant feedback: inaccurate brand recognition, missed commands, up to two-minute response latency, output hard to hear at maximum volume; direct OT Viva dictation worked well.

V76 changes only the iOS pilot. The explicitly confirmed fictional OT 71 WAV takes one round trip to the existing assistant POST, which independently authenticates, checks the exact fixture, capacity, RLS and daily quota, and uses the existing central model. No real-record audio, production changes, or Intelligence changes. The response has a 35-second client budget; an expired attempt is never retried automatically, and a server attempt may still consume quota. Late replies are discarded. The app speaks a short timeout notice and returns to the local waiting turn when continuous pilot mode is active. A recognized partial start that lacks final confirmation requests repetition without opening a question. Manual explicit consent is available during the confirmation turn after the preview, not during processing; the V74 button remains. Trial speech is slightly slower for intelligibility, not louder than system limits.

Physical acceptance (quiet/private, fictional information only, never in a hazardous work position):
1. Select RMSIC - Piloto / OT 71 and enable Consultas abiertas. Start V76 and say Nueva consulta without the brand name. Ask what measurements are registered. Confirm by exact Enviar consulta or by deliberate tap after the preview. Compare transcripts and answer (24 Vdc, no confirmed cause).
2. Repeat another turn; verify the app reports readiness after speech. Try negated or incomplete consent: no audio upload. Discard.
3. With a slow or missing connection after consent, verify timeout (35 seconds client budget, plus local playback), no automatic resend, and a new question may be started. Cancel/background/lock/Bluetooth loss must still invalidate the turn. Preserve quota across failures.
4. Compare audibility at a safe listening volume with V75. Do not increase beyond device limits or compromise hearing protection. Confirm regular offline observation and V74 mode remain unchanged.

No production merge. V76 is not field validated until signed installation and physical acceptance.
