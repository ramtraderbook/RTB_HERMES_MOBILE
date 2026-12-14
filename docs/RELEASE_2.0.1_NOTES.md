# RTB Hermes Mobile 2.0.1

Maintenance release fixing image and file attachments on Hermes 1.0.

- Hermes 1.0 gateway session authority requires a per-connection `session.resume`
  subscription before attachment uploads. The client now ensures the session is
  resumed on the current socket, and on a `permission_denied` / `resume required`
  refusal resumes once and retries the attach once.
- Fixes attached images and pasted-text `.txt` attachments failing with "No se
  pudo enviar el mensaje" while plain text worked; the prompt is never duplicated.
- Legacy non-authority servers keep their existing attach behavior.
