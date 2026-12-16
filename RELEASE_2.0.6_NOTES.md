# RTB Hermes Mobile 2.0.6

Novedades de seguridad, conexión y envío, con mejoras tomadas de la versión 1.5.0 de la app original.

**Seguridad**

- La conexión de voz ya no sigue redirecciones que podían exponer tu sesión.
- Los registros de la app ocultan los códigos que se usan para acceder a tu sesión (tokens y tickets).
- En la pantalla bloqueada, las aprobaciones y preguntas ya no muestran el nombre del chat.
- El visor HTML se recupera si falla, no muestra ventanas emergentes y solo abre los links que tocás, después de pedirte confirmación.

**Conexión y envío**

- Si tu sesión vence, la app vuelve a iniciar sesión sola. Si el servidor rechaza tu clave varias veces, deja de reintentar.
- La app recupera respuestas que se cortaron y sigue las que empezaron en otro dispositivo.
- Si no queda claro si un mensaje salió, la app sigue el envío sin reenviarlo y te devuelve el texto que escribiste.
- Si el servidor se reinicia y pierde una respuesta en curso, la app te ofrece descartarla y te pide confirmación.
- Los mensajes en cola ya no se duplican.

**Archivo y borradores**

- Podés archivar o restaurar varios chats a la vez. La app te pide confirmación y, si alguno falla, queda seleccionado para que puedas reintentar.
- Podés deslizar un chat para archivarlo si activaste ese gesto. La acción también está disponible con TalkBack.
- Si un chat archivado tiene un borrador, sigue archivado y conserva el borrador.

**Compatibilidad con Hermes**

- Con la nueva actualización de Hermes, el modelo y el nivel de esfuerzo que muestra la app se actualizan solos.
