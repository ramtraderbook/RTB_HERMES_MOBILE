# RTB Hermes Mobile 2.0.3

Novedades para servidores Hermes 1.0.4.

- El selector de modelos muestra el uso y los límites por proveedor cuando el servidor los informa.
- Podés adjuntar archivos de audio y video de hasta 64 MiB en servidores Hermes 1.0.4 compatibles. Si el servidor no los acepta, la aplicación muestra un mensaje claro.
- Las opciones de voz y dictado provienen del servidor, incluidas DeepInfra TTS y Gemini STT cuando están disponibles.
- Los modos de voz en vivo no compatibles se rechazan con un mensaje, en lugar de cambiar silenciosamente a otra voz.

**Limitación conocida:** los archivos adjuntos preparados antes de una reconexión no se vuelven a preparar automáticamente. Si una respuesta ignora el archivo adjunto, volvé a enviarlo.

Los servidores anteriores conservan su comportamiento existente.
