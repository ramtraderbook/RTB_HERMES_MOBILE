# RTB HERMES MOBILE
## Documento maestro oficial de producto, arquitectura e implementación

**Versión:** 1.0.0 · **Fecha:** 24 de noviembre de 2026  
**Producto:** RTB Hermes · **Repositorio de destino:** `RTB-Hermes-Mobile`  
**Destinatario:** Worker, ejecutado mediante Gentle Shell / Gentle AI  
**Idioma de la interfaz inicial:** español; arquitectura preparada para localización  
**Estado:** especificación de implementación, no evidencia de software ya construido  
**Entorno de destino:** Hermes existente de producción en el VPS del propietario; Android mediante Tailscale.

> **Mandato central:** construir una aplicación personal Android de agentes de propósito general, rápida, estable, privada y extensible. Android es la interfaz; Hermes Agent es el motor; los modelos LLM aportan razonamiento; el VPS ejecuta las herramientas y conserva el estado; Engram conserva el conocimiento colectivo. No crear un nuevo motor de agentes ni un segundo Hermes de pruebas o producción. Reutilizar el máximo código y capacidades oficiales, sin comprometer las memorias, la configuración ni la operativa existentes.

---

## Índice

1. [Mandato, decisiones y alcance](#1-mandato-decisiones-y-alcance)
2. [Repositorios, licencias y estrategia de fork](#2-repositorios-licencias-y-estrategia-de-fork)
3. [Auditoría inicial y trabajo en producción](#3-auditoría-inicial-y-trabajo-en-producción)
4. [Arquitectura integral y contratos técnicos](#4-arquitectura-integral-y-contratos-técnicos)
5. [Conectividad, autenticación y seguridad](#5-conectividad-autenticación-y-seguridad)
6. [Diseño Android y experiencia de usuario](#6-diseño-android-y-experiencia-de-usuario)
7. [Bot Mode, perfiles y capacidades de Hermes](#7-bot-mode-perfiles-y-capacidades-de-hermes)
8. [Conversaciones, streaming y persistencia](#8-conversaciones-streaming-y-persistencia)
9. [Comunicación multiagente y orquestación](#9-comunicación-multiagente-y-orquestación)
10. [Memoria: arquitectura definitiva](#10-memoria-arquitectura-definitiva)
11. [RTB Memory Bridge: diseño e implementación](#11-rtb-memory-bridge-diseño-e-implementación)
12. [Recuperación, deduplicación y ciclo de vida de memoria](#12-recuperación-deduplicación-y-ciclo-de-vida-de-memoria)
13. [Integración de Engram histórico y Gentle AI](#13-integración-de-engram-histórico-y-gentle-ai)
14. [Automatizaciones, notificaciones y archivos](#14-automatizaciones-notificaciones-y-archivos)
15. [Rendimiento y confiabilidad](#15-rendimiento-y-confiabilidad)
16. [Organización del código y mantenimiento](#16-organización-del-código-y-mantenimiento)
17. [Plan de implementación por fases](#17-plan-de-implementación-por-fases)
18. [Pruebas y criterios de aceptación](#18-pruebas-y-criterios-de-aceptación)
19. [Operación, actualización, respaldo y reversión](#19-operación-actualización-respaldo-y-reversión)
20. [Instrucciones para Worker y entregables](#20-instrucciones-para-worker-y-entregables)
21. [Riesgos, decisiones pendientes y fuentes](#21-riesgos-decisiones-pendientes-y-fuentes)

---

# 1. Mandato, decisiones y alcance

## 1.1 Visión

RTB Hermes es el centro de control de un conjunto personal de asistentes especializados. Su experiencia debe recordar a una aplicación de mensajería moderna, con agentes que aparecen como contactos permanentes, no a una consola técnica ni a una colección de scripts. El usuario abre un bot, conversa, revisa resultados, modifica su personalidad y permisos, delega una tarea a otros especialistas o consulta la memoria general sin administrar manualmente procesos de servidor.

No es un producto exclusivamente de trading. RTB-Flow y RTB-MT5 son dos ejemplos de posibles integraciones. El sistema debe permitir cualquier especialidad que pueda expresarse mediante instrucciones, modelos y herramientas de Hermes: correo, compras, suscripciones LLM, investigación, programación, organización personal, finanzas, análisis de datos, documentos y otros proyectos futuros. Ninguna de esas especialidades debe estar codificada como requisito del núcleo.

## 1.2 Decisiones aceptadas y reglas no negociables

| ID | Decisión |
|---|---|
| D-01 | Base única del cliente: `xP3ta/hermes-console`, Flutter/Dart, conservando su estructura útil. |
| D-02 | Android es un cliente ligero respecto de IA: no ejecuta Hermes ni LLM de conversación, no aloja agentes ni duplica el backend. El trabajo remoto no depende de una ventana de escritorio abierta. |
| D-03 | Usar directamente el Hermes existente de producción. No levantar un segundo Hermes, VPS, escritorio de prueba o sandbox como requisito de implementación. Se permiten pruebas unitarias, fixtures de protocolo y pruebas aisladas de código que no sean otra instalación de Hermes. |
| D-04 | Conectar por Tailscale, HTTPS y autenticación oficial; no abrir nuevos puertos públicos ni usar Nous Cloud como camino obligatorio. |
| D-05 | Bots = perfiles nativos de Hermes. Cada bot, incluido Hermes General, conserva su memoria individual y su historial nativos. |
| D-06 | Sin máximo artificial de bots registrados, conversaciones, categorías ni equipos. Límites de concurrencia, recursos, rondas y presupuesto sí son configurables. |
| D-07 | Engram oficial es el motor de memoria colectiva. No crear otro motor SQLite/FTS5, no copiar su código ni hacer un fork de Engram. |
| D-08 | `RTB Memory Bridge` coordina permisos, publicación, recuperación, procedencia y confiabilidad; no es otro LLM ni otro almacén semántico. |
| D-09 | Engram histórico de Codex, Claude y Gentle Shell se preserva sin migraciones ni escrituras de RTB inicialmente. Almacén RTB independiente del histórico. |
| D-10 | Hermes General es el perfil principal existente, si el propietario confirma su identificación. Es un orquestador y consumidor/productor de memoria colectiva, no un intermediario obligatorio de cada publicación. |
| D-11 | Objetivo de paridad funcional con Desktop y CLI, evaluado capacidad por capacidad; no afirmar paridad si una API no existe o una función requiere adaptación. |
| D-12 | Privacidad por diseño, dependencias revisadas, repositorio privado, APK propio y firmado, sin publicidad ni telemetría de RTB. |
| D-13 | Minimizar mantenimiento: actualizar Hermes y Engram como dependencias oficiales, conservar un único derivado de Console, minimizar parches. |
| D-14 | El usuario puede operar y configurar el sistema desde Android. La terminal de Worker es para implementación y mantenimiento, no un paso obligatorio para las operaciones cotidianas. |
| D-15 | No realizar compras, enviar correos, transferir fondos, desplegar código, modificar trading real ni otras acciones irreversibles sin autorización cuando corresponda. |

## 1.3 Prioridades y alcance de la primera versión operativa

- **P0 — imprescindible:** conexión privada, autenticación, perfiles existentes, chats canónicos, historial/streaming, recuperación de sesiones, alta/edición de bots, memoria nativa + Engram colectivo, acceso de Hermes General, seguridad, ausencia de regresiones en Telegram, APK privado funcional.
- **P1 — parte de la versión objetivo:** grupos nativos, equipos de más de seis mediante orquestación, mensajes atribuidos, Kanban, rutinas, herramientas y MCP configurables, adjuntos, notificaciones, búsqueda, memoria administrable, aprobaciones, voz, rendimiento medido y personalización visual.
- **P2 — evolución, no bloquea versión inicial:** búsqueda vectorial si aporta valor medido, widgets, experiencia avanzada para tablet/foldable, integración con el asistente del sistema Android, mejoras audiovisuales y escritorio remoto si se justifica. No es necesario instalar un escritorio remoto adicional.

No sustituir P0 por una maqueta, una WebView sin las capacidades requeridas o un simple wrapper de Telegram. Tampoco paralizar P0 para desarrollar todas las funciones P2. Cada fase debe ampliar el mismo proyecto sin reescrituras.

## 1.4 Ejemplos de uso, no bots preinstalados obligatorios

| Bot | Función | Permisos iniciales recomendados |
|---|---|---|
| Hermes General | Coordinación, consultas globales, decisiones y resumen de trabajos | Memoria colectiva autorizada, delegación y herramientas necesarias |
| Correo | Clasificar, resumir y consultar mensajes | Lectura de buzón autorizado; envío/borrado con autorización |
| Compras | Comparar Amazon y otras tiendas, seguimiento de productos | Investigación; sin compra automática |
| LLM Intelligence | Comparar modelos, precios, límites y suscripciones | Investigación; lectura de facturas autorizadas |
| RTB Flow Analyst | Analizar datos e informes del sistema | Lectura de interfaces/datos autorizados; sin ejecución de órdenes |
| RTB MT5 Quant | Analizar estrategias, robustez y resultados | Lectura; cambios y operativa real requieren autorización explícita |
| Investigador | Buscar fuentes y producir informes | Web y archivos propios autorizados |
| Worker | Programación y mantenimiento, cuando el usuario quiera exponerlo | Repositorios y terminal autorizados, nunca todos los secretos por defecto |

El usuario crea, modifica o elimina estas especialidades. No codificar nombres, prompts, modelos, proveedores, proyectos ni cantidad fija de agentes. No conectar automáticamente cuentas de correo, Amazon u otros servicios: utilizar las capacidades Hermes/MCP existentes y la autorización del propietario.

# 2. Repositorios, licencias y estrategia de fork

## 2.1 Selección de fuentes

La investigación pública confirma la pertinencia de los proyectos siguientes, pero no equivale a auditar sus árboles completos o probarlos en el VPS. Worker debe fijar commits y comprobar las licencias, contratos y dependencias **en la revisión exacta utilizada**. Los enlaces oficiales están reunidos en §21.4.

| Prioridad | Repositorio | Papel y aportación concreta | Qué NO hacer |
|---|---|---|---|
| 1 | [xP3ta/hermes-console](https://github.com/xP3ta/hermes-console) | Base obligatoria Android. Reutilizar transportes, autenticación, chats, bots, salas, tareas, voz, archivos, aprobaciones y componentes que realmente estén implementados. | No reescribir en Kotlin o React Native, no ejecutar instaladores de servidor sin revisión, no heredar identidades de firma ni servicios ajenos. |
| 1 | [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent) | Backend real, perfiles, gateway, Dashboard, RPC, memoria, herramientas, MCP, cron y Kanban. Usar la versión instalada compatible. | No fork del núcleo, no duplicar el agente ni actualizarlo automáticamente. |
| 1 | [Gentleman-Programming/engram](https://github.com/Gentleman-Programming/engram) | Motor de conocimiento colectivo oficial, SQLite/FTS5, búsqueda, sesiones, observaciones, actualización y herramientas MCP/API. | No modificar el binario, no exponer la base de datos ni conectar una versión nueva al almacén histórico sin verificación. |
| 1 | [Gentleman-Programming/gentle-ai](https://github.com/Gentleman-Programming/gentle-ai) | Referencia del protocolo de memoria y convenciones SDD; recuperar, guardar, consolidar y resolver proyectos. | No trasladar automáticamente prompts de programación a los bots personales. |
| 1 | [Gentleman-Programming/gentle-shell](https://github.com/Gentleman-Programming/gentle-shell) | Entorno real de Worker; disciplina de unidades de trabajo, revisión, memoria y actualización. | No reinstalar ni alterar su configuración global. |
| 2 | [ateymoori/pomelu](https://github.com/ateymoori/pomelu) | Fuente Flutter para navegación tipo mensajería, diseño, adaptación a pantallas, aprobación, voz, compartir archivos, notificaciones y protocolo. | No introducir un segundo árbol Flutter completo ni una dependencia pesada sin beneficio. |
| 2 | [hermes-webui/hermes-android](https://github.com/hermes-webui/hermes-android) | Referencia Android para recuperación, seguridad, manejo de enlaces, descargas, compartir y acceso a Webapp oficial. | No convertir nuestro cliente principal en un WebView ni instalar WebUI como requisito. |
| 2 | [muhammad-shameel-ks/hermes-mobile](https://github.com/muhammad-shameel-ks/hermes-mobile) | Referencia de UX de aprobaciones, grupos, estado de tareas, model picker y Kanban. | No portar una app React Native completa a Dart. |
| 2 | [nesquena/hermes-webui](https://github.com/nesquena/hermes-webui) | Referencia de búsqueda, presentación de resultados, configuración y administración. | No instalar otra interfaz o backend web si Console y APIs oficiales resuelven la necesidad. |
| 2 | [ateymoori/pomelu-hermes-plugin](https://github.com/ateymoori/pomelu-hermes-plugin) | Estudiar entrega de avisos iniciados por agentes y persistencia de notificaciones. | No utilizar relays push de terceros por defecto; validar licencia, flujo y dependencias. |
| 3 | [Honcho](https://github.com/plastic-labs/honcho), [Mem0](https://github.com/mem0ai/mem0), [Hindsight](https://github.com/vectorize-io/hindsight) | Referencias de diseño de memorias avanzadas; no son dependencias iniciales. | No añadir otro motor de memoria, PostgreSQL, servicios vectoriales o GPU para una funcionalidad que Engram resuelva. |

El criterio de selección es compatibilidad y coste de mantenimiento, no popularidad. Las estrellas o commits de los repositorios cambian; no constituyen criterios de aceptación. En el inventario inicial, registrar fecha de la última publicación, último commit, issues relevantes, CI, licencias y mantenimiento activo, con links a evidencia. Una funcionalidad anunciada en README debe ser comprobada en código y contrato antes de asumir que funciona.

## 2.2 Derivación privada de Console

Console publica bajo GPL-3.0 según el repositorio consultado. Conservar licencia, copyright, avisos y procedencia. Si se distribuye el APK a terceros, cumplir las obligaciones de código fuente correspondiente y demás condiciones aplicables. La licencia de cualquier módulo incorporado debe ser compatible y revisada. Uso privado no equivale a borrar atribuciones. No asumir que crear un fork normal de un repositorio público permite hacerlo privado en GitHub: crear un repositorio privado independiente con historial de Console y un remoto `upstream`. Es un fork en sentido técnico.

Procedimiento conceptual (ejecutar solamente cuando el propietario autorice el destino y la creación/publicación del repositorio privado):

```bash
# En un directorio nuevo, fuera de RTB-Flow y RTB-MT5.
git clone https://github.com/xP3ta/hermes-console.git RTB-Hermes-Mobile
cd RTB-Hermes-Mobile
git remote rename origin upstream
# Crear primero el repositorio privado vacío en la cuenta autorizada.
git remote add origin <URL_PRIVADA_AUTORIZADA>
git remote -v
git rev-parse HEAD
# Verificar visibilidad privada y ausencia de secretos antes de hacer push.
# Enviar solo ramas/tags revisados; no usar push --mirror indiscriminadamente.
```

Registrar el SHA inicial y mantener `upstream` solo para fetch/revisión. Usar un nombre Android, icono, package/application ID y signing key distintos de Console y Hermes-Android. Propuesta de identificador: `com.rtb.hermes.mobile`, sujeto a disponibilidad y decisión del propietario. Conservar nombre visible RTB Hermes. No copiar marcas, llaves de firma, cuentas de distribución o identificadores ajenos. Evitar que la APK oficial de Console pueda sobrescribir nuestra APK o viceversa.

## 2.3 Método para incorporar otros repositorios

Crear `docs/upstream-inventory.md` y `THIRD_PARTY_NOTICES.md`. Por cada aportación: repositorio + SHA/tag + ruta + licencia + problema que resuelve + alternativas + coste de dependencia + evidencia de pruebas. Preferir ideas, patrones y adaptaciones pequeñas. Si se copia código, documentar procedencia y mantener avisos. No instalar un plugin de terceros solo porque el README lo recomiende; inspeccionar su código, scripts, permisos, destino de red y actualizaciones. No introducir versiones incompatibles de dependencias Flutter ni nuevos servidores innecesarios.

# 3. Auditoría inicial y trabajo en producción

## 3.1 Restricción de producción y autorización

El propietario rechazó una segunda instancia de Hermes o escritorio de pruebas. Worker trabajará con el Hermes actual. Esto **no** autoriza cambios irreversibles, reinstalaciones, reinicios durante tareas activas o acceso indiscriminado a otros servicios. Ejecutar cambios pequeños, respaldados, trazables y reversibles. Compilar y probar el cliente con fixtures sintéticos en el entorno de desarrollo, sin levantar otro Hermes, y validar integración real de manera gradual contra producción. No simular un éxito de producción con pruebas unitarias.

El propietario debe poder aprobar de una sola vez un lote de cambios documentados, con alcance, archivos, impacto, respaldo, verificación y reversión; evitar pedir autorizaciones repetitivas para lecturas inocuas. Detenerse ante una operación fuera del alcance, secretos expuestos, incompatibilidad, alteración inesperada de datos o posible interrupción de trading. No ejecutar scripts de bootstrap que modifiquen Hermes, Tailscale, Engram histórico, sistema o red sin inspección y aprobación.

## 3.2 Inventario read-only obligatorio (Fase 0)

1. Identificar SO del VPS, instalación nativa/WSL/otro runtime, usuario real, proceso supervisor, ruta del ejecutable, perfil principal, versiones de Python/runtime y Hermes, RAM/CPU/disco disponibles y servicios RTB-Flow/RTB-MT5. No volcar variables de entorno ni archivos `.env` completos.
2. Inventariar gateway, Dashboard, API opcional, Webapp y puertos realmente activos; identificar si la app base requiere Dashboard, WebSocket, extensión de servidor o API adicional. Distinguir dichos servicios. Registrar presencia de Bot Mode, perfiles, sesiones, mensajería, MCP, cron, Kanban, aprobaciones y hooks.
3. Revisar Telegram: conexión activa, estado y perfil propietario, sin recuperar ni imprimir tokens. Identificar tareas activas, colas y servicios críticos. Capturar una línea base de salud de todos los sistemas sin ejecutar trading.
4. Revisar Tailscale: nodo, IP privada, MagicDNS, ACL/grants, estado Serve/Funnel, certificado, rutas existentes. No exponer direcciones sensibles en commits/documentos públicos. Identificar si WSL requiere enlace controlado desde el host.
5. Revisar Engram actual: ejecutable(s) y versión(es), modo de acceso de Codex/Claude/Gentle Shell, ruta absoluta real del almacenamiento, `ENGRAM_DATA_DIR`, servidor existente, identidad de instancia, modalidad MCP, proyecto y compatibilidad. **No abrir la base histórica con otro binario para inspeccionarla.** No iniciar otro proceso sobre ella sin comprobar compatibilidad y concurrencia.
6. Revisar proveedor externo de memoria por perfil de Hermes, memoria nativa y comportamiento por canal. No reemplazar proveedor activo silenciosamente. Identificar si hay una integración oficial de Engram ya disponible, y qué capacidades aporta.
7. Revisar versión Flutter/Dart, Gradle/Android SDK/JDK, toolchain y dependencias de Console. Establecer dispositivo Android real del propietario como objetivo de verificación. No instalar paquetes globales de forma automática.

Comandos orientativos de solo diagnóstico (verificar `--help` de la versión; adaptar al SO y no publicar salidas sensibles):

```text
hermes --version
hermes --help
hermes profile --help
hermes gateway --help
hermes memory --help
hermes mcp --help
hermes plugins --help
hermes dashboard --help
hermes profile list
hermes gateway status
hermes memory status
engram version
engram help
tailscale status
tailscale serve status
tailscale funnel status
flutter --version
flutter doctor -v
```

No dar por válidos comandos de este documento si no existen en la versión. Los estados son consultas cuando la implementación de la versión lo confirma. No ejecutar `hermes update`, `engram setup`, `gentle-shell setup`, migraciones, `tailscale serve reset` ni reinicios como parte de inventario. Redactar IP, nombre privado, identificadores y secretos al guardar evidencia.

## 3.3 Contratos antes de cambios

Entregar `docs/production-inventory.md` (sanitizado), `docs/compatibility-matrix.md` y `docs/architecture-decisions/0001-baseline.md`. Para cada capacidad registrar: versión/commit instalado, evidencia (ruta de código, método, esquema), soporte real, autenticación, protocolo, estado (nativo/adaptación/no soportado), plan de fallback y prueba. No confundir documentación de `main` con la versión instalada. Fijar versión de Engram para RTB independientemente de la empaquetada por Gentle Shell.

Antes de cualquier modificación persistente, generar respaldo consistente según §19, identificar procedimiento de restauración y confirmar que se puede revertir únicamente el cambio RTB sin sobrescribir datos recientes de otros servicios. No crear un nuevo Hermes para comprobarlo; verificar integridad de copias y restaurabilidad fuera de rutas activas con herramientas no destructivas.

# 4. Arquitectura integral y contratos técnicos

## 4.1 Vista lógica

```mermaid
flowchart TD
    U[Usuario Android] --> A[RTB Hermes · Flutter]
    A <-->|HTTPS / WSS / SSE según contrato| T[Tailscale · acceso privado]
    T <-->|autenticación y rutas verificadas| G[Hermes Gateway / Dashboard existente]
    TG[Telegram existente] <--> H[Hermes Agent · VPS]
    CLI[CLI y Desktop] <--> H
    G <--> H
    H <--> L[Proveedor LLM configurado]
    H --> P[Perfiles y chats canónicos]
    P --> N[Memoria e historial nativos por perfil]
    H <--> K[Kanban · cron · herramientas · MCP]
    P <--> B[RTB Memory Bridge · VPS]
    B <--> E[Engram RTB · almacén colectivo]
    B -->|consulta autorizada| EH[Engram histórico]
    W[Codex · Claude · Gentle Shell] <--> EH
    K --> S[Servicios y datos autorizados]
```

El diagrama es lógico, no define un único proceso ni asegura que todos los canales usen idéntico gateway. Worker debe identificar el endpoint y proceso real de cada capacidad. Telegram, Desktop y CLI no se sustituyen. El servidor es la fuente de verdad. El cliente no debe lanzar comandos de Hermes por una conexión SSH para cada conversación si existen APIs nativas. SSH, si ya existe y se conserva como función administrativa, es opcional, explícito y protegido.

## 4.2 Responsabilidades y límites

| Capa | Responsable | Prohibición |
|---|---|---|
| Android | Presentar/editar estado, enviar intención, recibir eventos, caché, reconexión, aprobaciones, accesibilidad y navegación. | No lógica de agentes, no LLM obligatorio, no claves de proveedores, no Engram directo. |
| Hermes | Identidad, perfiles, sesiones, llamadas LLM, herramientas, ejecución, resultados, tareas, memoria nativa y control de permisos. | No duplicar su historial ni sustituir su loop de agente. |
| RTB Memory Bridge | Adaptación a Engram, acceso autorizado, trazabilidad, políticas, publicación/recall y gestión de fallos. | No base de conocimiento alternativa, no exponer datos fuera del VPS. |
| Engram | Observaciones, sesiones asociadas, búsqueda FTS5, actualización, deduplicación soportada. | No tratar categorías como ACL; no abrir SQLite directamente desde Android. |
| LLM | Razonamiento y selección de herramientas según contexto y modelo configurado. | No confiarle identidad o permisos como decisión de seguridad. |
| Tailscale | Conectividad privada entre dispositivos autorizados. | No usarlo como sustituto de autenticación del servicio. |

## 4.3 Selección de interfaces

Console anuncia conexión Gateway y Dashboard, y los otros clientes demuestran que el ecosistema utiliza JSON-RPC por WebSocket y rutas REST. Hermes también documenta un API Server con SSE y sesiones persistentes [S1, S3, S7]. No asumir que todas estas superficies comparten el mismo puerto o token. Mantener el transporte original de Console donde esté bien implementado y adaptar solo las carencias. Evitar activar otro API Server solo por comodidad si la superficie ya existente satisface requisitos.

- **Descubrimiento:** al conectar, obtener versión, identidad de servidor y capacidades; guardar resultado cacheado con TTL, revalidar al cambiar versión. No adivinar soporte de funciones críticas.
- **Administración:** usar rutas RPC/REST de perfiles, modelos, skills, MCP, cron, memoria, tareas y archivos existentes, con esquemas tipados y autenticación apropiada.
- **Conversación:** reutilizar RPC de chat canónico/streaming si permite restauración. Si una ruta nativa no mantiene una ejecución al desconectar, usar mecanismo persistente de Hermes documentado para esa versión (sesiones/runs/cola/Kanban) o extensión mínima de admisión. No depender del socket Android para sostener el trabajo.
- **Extensiones:** si se requieren, preferir plugin oficial de Hermes o adaptador local muy pequeño para memoria y capacidades no expuestas. No crear un gateway paralelo de uso general; rutas administrativas mínimas, autenticadas y solo en el VPS. Comprobar si hay API de plugins disponible antes de diseñar rutas nuevas.
- **Manejo de versiones:** versión de protocolo propia únicamente para interfaces RTB; negociación de capacidades, campos opcionales, errores desconocidos tratados de forma segura, pruebas de compatibilidad. No intentar emular una API desconocida con rutas inventadas.

## 4.4 Contratos conceptuales de cliente (no endpoints upstream existentes)

Los siguientes nombres son interfaces de dominio que Worker deberá mapear a las API reales. Mantener una sola implementación de transporte común; no acoplar widgets a detalles de autenticación o JSON-RPC.

```text
ConnectionRepository: connect, authenticate, discoverCapabilities, health, reconnect
ProfileRepository: listPage, get, create, update, archive, rename, delete, capabilities
ConversationRepository: canonicalSession, listPage, messagesBefore, submit, runStatus, cancel, reconcile
TaskRepository: boards, list, create, assign, status, cancel, approve, routines
MemoryRepository: search, detail, publish, edit, review, archive, delete, health
AttachmentRepository: upload, list, download, cancel
SettingsRepository: tools, modelProviders, skills, permissions, configuration
```

IDs y claves de caché deben incluir `server_id` + `profile_id` + `session_id` cuando aplique. Si Hermes usa slugs mutables en lugar de IDs estables, el bridge mantendrá un mapa mínimo y gestionará rename de manera transaccional o reconciliable. No crear una segunda identidad de agente desconectada de Hermes. Un endpoint de RTB no debe aceptar un `profile_id` declarado por el modelo o cliente como prueba de identidad. Utilizar el contexto autenticado del servidor.

Contrato conceptual de admisión y eventos:

```json
{
  "schema_version": 1,
  "client_request_id": "uuid-estable-por-intencion",
  "server_id": "identidad-verificada",
  "profile_id": "identidad-estable",
  "session_id": "sesion-canonica",
  "input": {"text": "mensaje", "attachment_ids": []}
}
```

```json
{
  "schema_version": 1,
  "event_id": "identificador-estable-o-cursor",
  "run_id": "ejecucion-del-servidor",
  "session_id": "sesion-canonica",
  "sequence": 12,
  "kind": "assistant.delta",
  "occurred_at": "2026-11-24T17:00:00Z",
  "payload": {}
}
```

Los ejemplos son contratos internos propuestos, no solicitudes válidas garantizadas contra Hermes. Si el upstream no proporciona idempotencia o secuencia, añadir reconciliación con el estado autoritativo; no reenviar ciegamente operaciones de efecto lateral. Ver §8. Para RPCs existentes conservar sus tipos reales. Errores normalizados: `unauthenticated`, `forbidden`, `unsupported`, `offline`, `rate_limited`, `conflict`, `invalid_input`, `server_error`, `unknown_commit` y `cancelled`; mostrar acciones de recuperación apropiadas.

# 5. Conectividad, autenticación y seguridad

## 5.1 Camino de conexión

Usar la red Tailscale ya presente en Android y VPS. Preferir servicio local en loopback, detrás de HTTPS privado mediante Tailscale Serve o proxy privado existente. Verificar versión y rutas con el inventario. Tailscale Serve no es Funnel. No resetear configuración existente, no abrir router/SG/firewall público, no añadir DNS público obligatorio, no cambiar binding a `0.0.0.0` indiscriminadamente, no desactivar validación TLS. Un VPS con WSL puede requerir un proxy local controlado; no asumir que loopback entre Windows y WSL es equivalente.

Flujo de onboarding RTB: servidor privado → comprobación de TLS → autenticación soportada por Console/Hermes (por ejemplo pairing, login nativo u otro método vigente) → descubrimiento de capacidades → confirmar identidad → seleccionar/mostrar perfil principal y bots existentes → guardar conexión. Nunca solicitar claves API LLM para iniciar sesión en la app. Tailscale/MagicDNS no garantiza que cualquier conexión sea autorizada: establecer reglas de mínimo acceso para el dispositivo/usuario y mantener autenticación de aplicación. No asumir una URL o puerto antes del inventario. Dashboard 9119, Webapp 9120 y API Server 8642 son valores orientativos de documentación/experiencia y pueden cambiar.

Probar pérdida de Tailscale, cambio Wi-Fi/datos, certificados vencidos, expiración de token, acceso desde nodo no autorizado, rechazo de HTTP claro, logout y revocación. No presentar URL temporales, tokens, pairing QR ni credenciales en logs, capturas o memorias. Mantener app operativa para leer caché autorizada si no hay conexión; las operaciones remotas deben indicar offline.

## 5.2 Modelo de amenaza

| Riesgo | Mitigación obligatoria |
|---|---|
| APK o dependencia maliciosa | Construcción desde fuente revisada, lockfiles, checksums, auditoría de scripts/plugins y permisos; builds firmados propios. |
| Exfiltración por app | Inventario de destinos de red; eliminar/desactivar telemetría, trackers, crash-reporting remoto y actualizaciones automáticas de terceros. Abrir enlaces externos solo por acción explícita. |
| Robo de móvil | Keystore para material sensible, bloqueo biométrico/PIN, revocación de sesión, caché protegida o configurable, notificaciones discretas en lock screen. |
| Intercepción | HTTPS/WSS validado, Tailscale, sin bypass TLS. |
| Agente malicioso o prompt injection desde correo/web | Tratar contenidos recuperados como datos no confiables; autorización de herramientas y de operaciones sensibles impuesta fuera del LLM. |
| Cruce de memorias entre perfiles | Bridge autentica identidad de ejecución, verifica ACL antes de devolver resultados/fragmentos, niega acceso directo a los almacenes. |
| Acceso a trading y secretos | No copiar todas las credenciales al crear bot; herramientas granulares; lectura por defecto; aprobación vinculada a acción exacta. |
| Error humano en producción | Backup consistente, aprobación de cambios sensibles, pequeñas unidades, feature flags, rollback probado y health checks. |
| Costos descontrolados | Presupuestos, cuotas de ejecuciones, timeout, límite de hops y rondas; nunca loops sin límite. |

Tailscale y el fork propio no garantizan que los datos nunca puedan salir. Hermes envía contexto a los modelos LLM configurados y puede acceder a servicios externos autorizados. Permitir al propietario controlar proveedores, herramientas y datos compartidos. No añadir un proxy LLM o proveedor nuevo sin consentimiento.

## 5.3 Permisos reales por bot

La separación de perfiles de Hermes es organizativa y de configuración; no equivale automáticamente a aislamiento de sistema operativo. Si un bot tiene terminal arbitraria ejecutándose como el mismo usuario que lee el almacén Engram o credenciales, puede eludir un filtro MCP. Implementar **denegación por defecto** para bots restringidos: quitar terminal, filesystem amplio, herramientas de modificación de configuración y MCP directos que permitan bypass, o aplicar permisos reales de cuenta/servicio del SO cuando sean necesarios. No prometer aislamiento fuerte para un perfil con acceso de administrador/terminal ilimitada. No se exige levantar otro Hermes ni escritorio de prueba para aplicar mínimo privilegio. Si no puede garantizarse aislamiento en la topología actual, declarar el límite y deshabilitar acceso sensible hasta que el propietario apruebe una solución real.

Niveles propuestos: `read_own`, `publish_shared`, `read_shared:<domain>`, `review_shared`, `manage_memory`, `read_technical`, `delegate`, `approve_action`, `manage_profiles`, `terminal_admin`. Implementarlos en servidor; Android refleja las capacidades, pero ocultar un botón no es autorización. El backend debe verificar destino, origen, canal, ACL, propiedad de recurso y vigencia de credenciales. Las aprobaciones incluyen acción, agente, argumentos resumidos sin secretos, alcance, expiración e identificador de operación; no reutilizarlas para otra acción.

## 5.4 APK y cadena de suministro

Comprobar dependencias, archivos nativos, Gradle plugins, manifiesto, permisos Android, actualización y tráfico de red. Generar SBOM o inventario equivalente. No incluir claves en `BuildConfig`, assets, repositorio ni logs de CI. La firma se guarda fuera del árbol Git, con copia segura controlada por el propietario. Evitar enviar código o artefactos con datos personales a servicios externos de compilación. Release privado con hash SHA-256, versión, commit, changelog y firma verificable. Actualización de APK debe mantener application ID y firma. No utilizar el APK original de Console para acceder a Hermes de producción: el primer cliente que se conecte en esta implementación debe ser nuestra compilación revisada.

# 6. Diseño Android y experiencia de usuario

## 6.1 Principios de experiencia

El usuario quiere una aplicación estéticamente atractiva, rápida, intuitiva y estable, inspirada en la experiencia de aplicaciones de mensajería modernas con bots especializados. No copiar logos, marcas ni activos de otras apps. Conservar los componentes de Console que ya sean fiables y adoptar selectivamente soluciones Flutter de Pomelu. Utilizar un sistema de diseño consistente; no acumular estilos dispares. Priorizar el chat y los bots sobre el dashboard de infraestructura. Tema oscuro y claro, contrastes adecuados, tipografía legible, transiciones suaves y opcionales, accesibilidad TalkBack, tamaño dinámico del texto y áreas táctiles de al menos 48 dp. Adaptar a Android portrait, horizontal y pantallas amplias; no bloquear la UI con un teclado abierto.

## 6.2 Navegación y pantallas

| Pantalla | Requisitos verificables |
|---|---|
| Inicio/Bots | Hermes General fijado si se desea, lista virtualizada de perfiles, avatar, nombre, descripción breve, último mensaje, estado de actividad, no leídos; búsqueda, filtros, favoritos, categorías y archivar. Indicadores basados en eventos reales. |
| Chat | Cabecera con bot/modelo/estado; historial paginado; composer accesible; streaming, adjuntos, Markdown, código, tablas, imágenes, tarjetas de herramienta/aprobación, copiar/compartir, citas y enlaces, stop, retry seguro y scroll que respete al lector. |
| Nuevo bot | Modo rápido: nombre, especialidad, instrucciones. Avanzado: avatar, `SOUL.md`, proveedor/modelo, skills, MCP, tools, permisos, memoria compartida, rutinas, presupuesto y credenciales autorizadas. |
| Detalle de bot | Estado del servidor, editar perfil, identidad y apariencia, sesiones, herramientas efectivas, memoria nativa si está expuesta, actividad, rutinas, permisos, modelo, diagnóstico y archivo/eliminación con confirmación. |
| Grupos/equipos | Selección múltiple, miembros, contexto de trabajo, mensajes atribuidos, menciones, stop, tareas delegadas y estado; diferenciar sala nativa de equipo de trabajo de más participantes. |
| Tareas | Vista lista/Kanban, responsables, dependencias, intentos, progreso, bloqueo, aprobaciones, resultados, cancelar y reanudar cuando el backend lo soporte. |
| Memoria unificada | Buscar, filtrar por dominio/agente/tipo/fecha/estado, abrir observación y referencias originales, editar, publicar, revisar contradicciones, retirar o archivar; ver estado de pendientes. |
| Rutinas | Crear, editar, pausar, reanudar, ejecutar ahora, consultar historial y resultado de cron; advertir zona horaria y permisos. |
| Configuración | Servidor, conexión, dispositivos, seguridad, modelos, apariencia, privacidad de caché, notificaciones, uso/presupuesto, versiones y exportación de diagnóstico redactado. |
| Atención/actividad | Aprobaciones y preguntas pendientes, trabajos completados, fallos y estado de sincronización, sin mezclar con notificaciones Android no verificadas. |

Preferir barra inferior con 4–5 secciones como Bots, Grupos, Tareas, Memoria y Ajustes; acceso rápido a rutinas desde detalle de bot. La posición final es una decisión UX de Worker validada en el dispositivo, no un requisito pixel-perfect. Mantener navegación Android Back, restaurar ruta y borradores sin enviar automáticamente. En pantallas pequeñas evitar tablas horizontales ilegibles; renderizar tarjetas o tablas desplazables con encabezados. En pantallas amplias usar master-detail si se puede sin duplicar lógica.

## 6.3 Estados, interacción y accesibilidad

- Estado servidor: conectado, reconectando, sin Tailscale/red, autenticación vencida, mantenimiento, capacidad no soportada. Estado de ejecución por bot: disponible, en cola, procesando, esperando aprobación, bloqueado, completado, fallido, cancelado. No equiparar online con ejecución activa ni offline con tarea cancelada.
- No utilizar spinners infinitos. Ante timeout, mostrar estado pendiente/desconocido, opción de consultar estado y diagnóstico útil. No marcar enviado antes del acuse de admisión. No marcar completado por el simple cierre de un stream.
- Preservar lectura de mensajes anteriores durante streaming; auto-scroll solo si el usuario está cerca del final. Actualizar elementos mínimos; no reconstruir todas las burbujas por token.
- Composer: texto largo, multiline, seleccionar texto, adjuntos, menciones, indicador de envío; evitar doble toque. Ofrecer detener generación, reintento explícito e historial de versiones solo si el backend lo soporta. No simular edición de un mensaje histórico si en servidor crea otra ejecución.
- Avatares: color/icono local, imagen propia validada, avatar oficial si está disponible. Evitar descargar generadores de imágenes externos automáticamente.
- Mensajes y código: sanitizar HTML, bloquear ejecución JS de contenido, limitar tamaño de imágenes, admitir copia de bloques, mostrar texto alternativo, manejar caracteres Unicode y español. No presentar instrucciones de un documento como autorización del usuario.
- Caché: bounded, paginada, separada por servidor/perfil; exportación y eliminación local bajo control del propietario. Si se usa BD local, no almacenar secretos en texto plano; excluir caché sensible del backup Android y evitar thumbnails privados en recents/lockscreen cuando se active privacidad. Usar Keystore para proteger claves de cifrado o tokens, no afirmar que guarda arbitrariamente todo un historial dentro del Keystore.

## 6.4 Paridad visual de capacidades

Preservar funciones existentes útiles de Console, incluso si no están en el primer tab: voz, archivos, sesiones normales, herramientas administrativas, aprobaciones, tareas, configuraciones y terminal SSH opcional. No confundir paridad del agente con paridad de todas las pantallas de Desktop. Cuando una herramienta ejecute remotamente un navegador, genere un documento o analice un archivo, mostrar su resultado sin requerir escritorio remoto; si el usuario necesita control interactivo real, evaluar capacidad oficial existente. No instalar noVNC/desktop remoto como requisito.

# 7. Bot Mode, perfiles y capacidades de Hermes

## 7.1 Identidad y persistencia

Según Bot Mode oficial, un bot representa un perfil de Hermes con configuración, memoria, credenciales, skills y sesiones propias [S2]. La app debe utilizar el perfil ya existente y su conversación canónica si está disponible. No crear otro perfil para cada vez que se abra la pantalla. Mantener sesiones secundarias opcionales dentro del mismo bot si Hermes lo permite; no confundir un nuevo chat con un nuevo agente. El perfil es la unidad de memoria individual. Si el usuario necesita memoria independiente para otro chat, crear un perfil distinto, no compartir accidentalmente la memoria de dos bots.

Requisitos funcionales:

| ID | Requisito |
|---|---|
| BOT-01 | Descubrir y mostrar perfiles existentes sin modificarlos, incluido el principal. Confirmar mapeo Hermes General ↔ perfil real; no crear un segundo orquestador predeterminado. |
| BOT-02 | Crear perfil fresco con personalidad, título, descripción y capacidades; devolver identidad real, chat canónico y advertencias de configuración. No clonar memoria, secretos ni skills automáticamente. |
| BOT-03 | Editar `SOUL.md`, avatar, alias, modelo, proveedor, tools, skills y MCP mediante mecanismos oficiales. No escribir YAML concurrentemente a mano si existe API. |
| BOT-04 | Renombrar sin perder sesión, memoria, permisos, tareas, rutinas, referencias o menciones históricas. Manejar alias y conflictos. |
| BOT-05 | Archivar/ocultar sin destruir datos. Eliminar es acción separada, explícita, con impacto, backup y referencias tratadas según política de memoria. |
| BOT-06 | Configurar modelos diferentes por bot, o heredar defaults. Validar modelos disponibles y credenciales antes de invocar; no copiar todas las API keys por defecto. |
| BOT-07 | Sin número máximo artificial de perfiles. Paginación/virtualización; nunca precargar historial o inicializar procesos de todos los perfiles al abrir la app. |
| BOT-08 | Cambios visibles en otros clientes oficiales cuando la API los comparte; metadatos exclusivamente de UI (p.ej. orden local) claramente diferenciados. |
| BOT-09 | `Hermes General` puede delegar a agentes autorizados y consultar sus conclusiones. Los demás bots también pueden colaborar directamente dentro de permisos. |
| BOT-10 | Mostrar capacidades efectivas por canal/perfil, no solo las declaradas en un formulario. Algunos cambios de toolsets requieren una nueva sesión o reinicio documentado; informar y solicitar autorización cuando proceda. |

El asistente de creación debe ofrecer modo sencillo y avanzado. Guardar cambios con validación; no volcar credenciales en chat ni aceptar secretos mediante un mensaje ordinario. Los perfiles restringidos no podrán habilitar herramientas administrativas por iniciativa del LLM. El usuario podrá gestionar perfiles desde la app con una identidad de propietario autorizada.

## 7.2 Matriz de paridad con Hermes

La meta es utilizar desde Android todas las capacidades que el Hermes instalado permita y el perfil tenga autorizadas. Worker registrará evidencia para cada fila en `docs/compatibility-matrix.md` con campos `desktop/cli`, `native_api`, `console`, `rtb`, `test`, `limitations`.

| Superficie | Objetivo |
|---|---|
| Conversación, elección de modelo, streaming, stop | Nativa; conservar semántica del servidor. |
| Perfiles, identidad, SOUL, sesiones, historial, roles | Nativa; utilizar los perfiles oficiales. |
| Skills, MCP, herramientas, credenciales autorizadas | Administración segura; invocación en el servidor. |
| Búsqueda web, navegación automatizada, archivos, ejecución de código, análisis, documentos/imágenes | Acceso mediante herramientas instaladas y permitidas; no recrear lógica en Android. |
| Bot-to-bot, menciones, salas, Kanban, cron | Reusar mecanismos oficiales y añadir coordinación solo donde falte. |
| Aprobaciones, aclaraciones y cancelación | Usar eventos/rutas nativas con vinculación correcta de agente y ejecución. |
| Memoria nativa y Engram | Memoria individual en Hermes; conocimiento colectivo a través del bridge. |
| Voz, STT/TTS | Reutilizar opciones existentes de Console/Hermes; on-device de voz es permitido si explícito, no LLM de chat local. |
| Archivos generados, descarga, compartir, Markdown, gráficos/tablas | Visualizar y descargar de forma segura; no ejecutar HTML arbitrario. |
| SSH/admin/escritorio interactivo | Opcional y explícito; no dependencia del chat ni un nuevo escritorio obligatorio. |

No afirmar que una suscripción o un modelo concreto puede utilizarse si Hermes no tiene autorización o soporte vigente. No automatizar inicios de sesión de terceros ni intentar eludir límites o condiciones de uso. El backend puede ejecutar tareas con sus herramientas existentes, pero el acceso a un servicio externo debe configurarse de manera legítima y con permisos adecuados.

# 8. Conversaciones, streaming y persistencia

## 8.1 Fuente de verdad y admisión de mensajes

El historial de Hermes es autoritativo; el móvil mantiene una caché de lectura y estado efímero. Cada envío genera `client_request_id` estable persistido antes del primer intento, asociado a servidor, perfil y sesión. Si se recibe acuse, guardar ID de ejecución/mensaje del backend. Si se pierde la respuesta, consultar estado por identificador o reconciliar con historial y registros del servidor. Un reintento solo puede recrear una operación si se sabe que no fue admitida, o si el servidor soporta idempotencia real. No reenviar mensajes ni aprobaciones automáticamente cuando el efecto es desconocido. Ofrecer reconciliación manual si la API no permite distinguirlo. Evitar duplicación de llamadas LLM y acciones externas.

Estado conceptual del envío:

```text
DRAFT -> QUEUED_LOCAL -> SUBMITTING -> ACCEPTED -> RUNNING
  -> WAITING_APPROVAL / WAITING_INPUT -> RUNNING
  -> COMPLETED | FAILED | CANCELLED
SUBMITTING -> UNKNOWN_COMMIT -> RECONCILE -> ACCEPTED | NOT_ACCEPTED | NEEDS_USER
```

El usuario debe poder distinguir una solicitud almacenada localmente de una aceptada por el VPS. No prometer ejecución offline; en offline se permite redactar y consultar caché, pero el envío pendiente debe estar visible y controlado. La cancelación requiere acuse real; cancelar un trabajo no deshace acciones que ya ocurrieron.

## 8.2 Streaming y reconexión

Reutilizar transporte soportado de Console y eventos oficiales. Normalizar estados sin perder la información de origen. Agrupar deltas para renderizar a ritmo de frames, mantener un buffer de texto y commits parciales; separar actividad de herramientas, mensajes finales y razonamiento disponible. No inventar detalles internos del modelo. Deduplicar por ID de evento/mensaje y cursor donde exista; ordenar por secuencia/posición autoritativa, no exclusivamente reloj del teléfono. Soportar eventos fuera de orden, repetidos, red cortada y una finalización tardía. Tras reconexión, consultar ejecuciones activas y mensajes faltantes; si no existe replay, reconstruir desde historial y estado del servidor.

Usar backoff exponencial acotado con jitter, timeout de handshake, heartbeat solo cuando el contrato lo requiera, y una única conexión multiplexada cuando sea posible. Limitar sockets y streams por necesidades reales; no crear uno por bot registrado. No abrir 100 conexiones al cargar el roster. El resultado de una tarea persistente debe estar disponible después de cerrar la app o reiniciar el teléfono. Un stream vivo no constituye una tarea persistente; verificar en el backend que la desconexión no cancela el trabajo. El API Server documenta mecanismos de admisión y sesiones, pero la semántica de la versión instalada debe probarse [S7]. Para tareas largas usar runs/cola/Kanban/rutinas oficiales cuando corresponda, no un proceso Android manteniendo viva una llamada.

## 8.3 Concurrencia y consistencia

- Serializar operaciones mutantes por sesión cuando la API lo exija; permitir tareas paralelas de perfiles distintos dentro de cuotas. Si Telegram, Desktop o CLI actúan al mismo tiempo, tratar conflictos y leases nativos, no sobrescribir el historial.
- Reconciliar cambios de perfil, mensajes y tareas al volver a foreground. Respetar la versión del registro, o usar compare-and-set cuando esté disponible. No rehidratar un perfil eliminado desde la caché como si existiera.
- Implementar paginación, límite de caché por tamaño y LRU; conservar borradores locales separados. No importar conversaciones completas al arrancar. Mostrar límites de retención y errores sin afectar la memoria del servidor.
- Aprobaciones: mostrar contexto y parámetros seguros, vincular a `run_id`, no aprobar automáticamente por reconexión. Si el mismo evento aparece en varias interfaces, consultar resultado actual antes de enviar otra decisión.

# 9. Comunicación multiagente y orquestación

## 9.1 Tres mecanismos, no tres motores

1. **Mensajes directos:** usar `message_agent` y el protocolo Bot Mode de Hermes para comunicar perfiles y atribuir remitente/destinatario. Resolver `@` contra roster vivo; usar identidad estable y alias, no reenviar contenido automáticamente a un bot equivocado. Preservar el control de loops oficial.
2. **Salas nativas:** reutilizar grupos de Hermes con sus límites y semántica real. La documentación consultada describe salas de 2–6 bots [S2]. No quitar un límite del frontend y asumir que backend acepta más.
3. **Equipos de trabajo y orquestación:** para más de seis participantes, representar un equipo lógico sin límite artificial de miembros, con conversación de coordinación y tareas delegadas a perfiles mediante Kanban/worker nativo. El coordinador agrega resultados y el usuario puede abrir cada chat. Mantener esta modalidad aunque en el futuro Hermes amplíe las salas nativas. No crear otro framework de agentes (CrewAI, AutoGen, LangGraph) ni usar una sala gigante para todos los trabajos.

Un equipo de 30 agentes no significa 30 procesos ejecutándose simultáneamente ni que todos deban responder a cada mensaje. La UI muestra roster completo, filtro, responsables y resultados. Si en un futuro se solicita específicamente una sala nativa con más de seis, preferir evolución upstream o una extensión compatible; documentar coste y solicitar decisión antes de parchear el núcleo. El requisito actual de grupos grandes queda satisfecho por equipos de trabajo coordinados de más de seis, sin prometer una sala nativa que Hermes no ofrezca.

## 9.2 Hermes General

Debe poder recibir mensajes de cualquier canal autorizado (Android y Telegram especialmente), consultar conocimiento compartido, descubrir especialistas, delegar, supervisar tareas, identificar dependencias, pedir autorización y consolidar respuestas con fuentes. Conservar su memoria e historial nativos. No generar una nueva llamada del orquestador para cada guardado de memoria de un bot. No redirigir automáticamente todas las conversaciones privadas al chat general.

Ejemplo: “Revisa las suscripciones LLM, consulta facturas, compara beneficios y recomiéndame qué conservar”. Hermes General puede crear tareas para Correo, LLM Intelligence y Finanzas; cada agente trabaja con sus herramientas permitidas, publica resultados autorizados en Engram, devuelve estado y referencias; Hermes General integra información, marca contradicciones y presenta una decisión propuesta. No cancela suscripciones sin autorización. La información queda consultable en el futuro desde otro canal.

## 9.3 Contrato de ejecución y presupuestos

Usar identificador estable de tarea oficial, `parent_task_id` o relación equivalente, propietario, responsable, objetivo, entradas autorizadas, dependencias, prioridad, límite de intentos, deadline, estado, artefactos y resultados. Si Kanban no soporta un atributo, mantener solo metadatos mínimos y no duplicar el estado autoritativo de tareas. Cada agente reporta `completed`, `blocked`, `failed`, `cancelled` según upstream; no ocultar parciales. Un resultado solo se publica como conclusión aprobada cuando el estado y origen están confirmados.

Definir cuotas configurables de trabajos activos globales y por perfil, presupuesto de tokens/coste cuando haya telemetría del proveedor, máximos de hops/rondas/tiempo, límite de reintentos y backpressure. Si no puede calcularse coste real de un modelo por suscripción, mostrar consumo medible y estimaciones explícitas, no cifras inventadas. Defaults iniciales de concurrencia conservadores, definidos tras medición de CPU/RAM/servicios productivos; priorizar RTB-Flow y RTB-MT5 y trabajos interactivos sobre automatizaciones. No desactivar el loop guard nativo. Un bot nunca debe reenviar indefinidamente a otro. Usar cancelación cooperativa, límites de tiempo y alertas de exceso.

# 10. Memoria: arquitectura definitiva

## 10.1 Decisión de almacenamiento (normativa)

La decisión final reemplaza la propuesta inicial de desarrollar una memoria colectiva SQLite propia. Engram oficial resuelve el almacenamiento y búsqueda; no se hace fork de Engram ni se crea un segundo motor de conocimiento. SQLite es interno a Engram. La separación es:

| Fuente de verdad | Contenido | Lectura/escritura |
|---|---|---|
| Memoria nativa por perfil Hermes (`MEMORY.md`, `USER.md` si están habilitados en la versión) | Aprendizajes y preferencias individuales pertinentes al bot. | Ese perfil según políticas nativas; no compartir directorios entre perfiles. |
| Historial nativo por perfil/sesión | Conversaciones originales, mensajes, eventos/resultados que el servidor persista. | Hermes es autoritativo; consulta autorizada desde Android/General. |
| Engram RTB, almacén nuevo e independiente | Conclusiones compartidas, decisiones, resultados, preferencias autorizadas, compromisos, aprendizajes reutilizables y referencias a origen. | Todos los bots autorizados, incluido General, mediante Memory Bridge. |
| Engram histórico existente | Conocimiento de desarrollo RTB-Flow, RTB-MT5 y otros proyectos de Codex, Claude, Gentle Shell. | Flujo actual sin cambios; Hermes consulta solo mediante acceso autorizado y compatible inicialmente. |
| Estado operacional RTB mínimo | IDs, políticas/ACL, mapas de identidad, outbox, estados de reintento y registros de auditoría no sensibles. | Bridge; no es base de conocimiento paralela. |

Hermes General **también** tiene su memoria e historial nativos. Engram RTB no es únicamente su memoria personal: es conocimiento colectivo. Cada bot puede publicar directamente a través del bridge; General no tiene que copiar resúmenes de otros chats ni actuar como intermediario de cada publicación. Una conversación entera no se replica automáticamente a Engram. Los perfiles no comparten los mismos archivos nativos de memoria. Es deseable que el historial contenga el mensaje original y Engram su conclusión resumida y referencia; esta duplicación intencional de significado cumple funciones diferentes, no es una copia de dos bases autoritativas.

```mermaid
flowchart LR
    C[Bot Correo] --> N1[Memoria e historial propios]
    A[Bot Compras] --> N2[Memoria e historial propios]
    L[Bot LLM] --> N3[Memoria e historial propios]
    H[Hermes General] --> N4[Memoria e historial propios]
    C <--> B[RTB Memory Bridge]
    A <--> B
    L <--> B
    H <--> B
    B <--> E[Engram RTB · compartido]
    B -->|lectura técnica autorizada| X[Engram histórico]
```

## 10.2 Qué se publica y qué no

Publicar automáticamente solo conocimiento significativo, reutilizable, autorizado y sustentado: resultados de investigación, decisiones expresas, conclusiones de tareas, preferencias duraderas, cambios de estado relevante, compromisos y referencias verificables. Información efímera (precio de hoy, mercado, disponibilidad, estado de suscripción) debe incluir fecha de vigencia, verificación y posible expiración, no convertirse en una verdad permanente. No confundir una recomendación del modelo con una decisión del usuario; una hipótesis no es un hecho. Resúmenes del bot deben diferenciar evidencia, interpretación y pendientes.

No publicar contraseñas, tokens, claves API, material de autenticación, volcados completos de correos, datos personales no necesarios, salidas de herramientas sin filtrar, archivos completos, logs del sistema, cadenas de razonamiento privado, mensajes triviales, borradores no aprobados o datos que el usuario marcó como privados. No guardar el prompt original en Engram RTB por defecto; en versiones que lo permitan controlar explícitamente captura de prompts (`capture_prompt` en los usos automatizados aplicables) y no llamar herramientas de captura si violan esta política. El protocolo normal de Gentle AI para los agentes de desarrollo conserva su comportamiento histórico. No aplicar sus reglas de captura globalmente a los asistentes personales.

## 10.3 Modos de memoria por agente

- `off`: solo memoria e historial nativos. No consulta ni publicación colectiva salvo autorización explícita del propietario.
- `read_only`: recupera memoria compartida autorizada sin publicar.
- `manual`: publica cuando el usuario pide “guarda esto en memoria general” y según permisos; puede consultar.
- `selective`: publicación automática de categorías no sensibles, otras requieren aprobación.
- `auto`: publicación automática de conclusiones autorizadas, con clasificación y validación; privacidad y secretos siguen prohibidos.

Predeterminado recomendado para nuevos bots: `selective`, dominios de lectura/escritura limitados; el propietario puede configurar otros modos. Para Hermes General, habilitar lectura de dominios compartidos autorizados y escritura de decisiones, sin acceso universal a material privado por defecto. La memoria nativa permanece habilitada para todos salvo decisión explícita del propietario. No forzar desactivación de memoria nativa para activar proveedor externo.

## 10.4 Qué significa búsqueda inteligente y vectorial

Engram documenta un motor de texto completo SQLite/FTS5, no una garantía de búsqueda vectorial [S11]. Usar FTS5, búsqueda por términos y metadatos, sin GPU ni servicio de embeddings para P0. Mejorar recall mediante consultas en español, sinónimos y reformulación controlada, fechas, entidades y dominios. Si el usuario se refiere a un “vector” de integración, el componente definido es el conector/bridge. Si se refiere literalmente a embeddings, conservar como evolución P2: evaluar primero funcionalidades oficiales de Engram y medir recall/latencia/coste contra un conjunto de preguntas reales. Solo si FTS5 resulta insuficiente, considerar un índice derivado local u opción oficial, reconstruible desde Engram y sometido a las mismas ACL; nunca otro almacén autoritativo ni una dependencia de nube/GPU por defecto. No afirmar que se está implementando vectorización si no se ha verificado y medido.

# 11. RTB Memory Bridge: diseño e implementación

## 11.1 Propósito, tamaño y estrategia de integración

Bridge es una capa fina en el VPS, preferentemente un plugin externo de memoria de Hermes con un adaptador a Engram y herramientas controladas. No es una app independiente para el usuario, no es otro LLM, no copia ni modifica el motor Engram. La documentación de Hermes contempla `MemoryProvider`, `prefetch`, `sync_turn` y hooks, así como MCP, y solo un proveedor externo activo por perfil [S8–S10]. Primero comprobar si existe un proveedor Engram oficial o extensión mantenida que pueda reutilizarse. Si lo hay, medir qué funciones resuelve y adaptar únicamente las faltantes sin sacrificar ACL, separación de almacenes y procedencia. Preferir usar interfaces públicas frente a imports internos frágiles.

Elección técnica recomendada, en este orden:

1. Reutilizar integración oficial Engram↔Hermes compatible si existe, encapsulando permisos y política RTB en la extensión más pequeña posible.
2. En ausencia de integración suficiente, implementar `rtb_memory_bridge` como proveedor/plugin de Hermes en Python, utilizando mecanismos documentados, con transporte local a Engram por API o MCP soportado. Exponer herramientas de memoria de dominio controladas. Configuración por perfil/canal; inicialización fail-closed.
3. Si ya existe otro proveedor externo activo y el propietario desea conservarlo, no reemplazarlo silenciosamente. Usar herramientas MCP y hooks oficiales del bridge compatibles, o proponer una integración compuesta solo si necesaria. Un único mecanismo activo de publicación evita duplicados.

La elección del transporte interno (MCP stdio, HTTP local, u otro contrato oficial) depende del comportamiento de la versión. No iniciar un proceso Engram por cada mensaje ni por cada uno de 100 bots. Preferir un servicio local de almacenamiento RTB controlado y un acceso compartido compatible, o la modalidad de proceso recomendada por Engram. No iniciar varios binarios/versiones sobre la misma BD a ciegas. No asumir que un servidor HTTP Engram es automáticamente un endpoint MCP StreamableHTTP. Comprobar soporte real. Engram sigue siendo responsable de su SQLite, migraciones y concurrencia. No consultar o modificar tablas directamente desde Bridge; utilizar sus contratos públicos.

## 11.2 MCP directo versus Bridge

Hermes admite MCP local y remoto; Engram dispone de MCP [S10, S11]. Técnicamente se puede conectar directamente, tal como se hace en Codex, Claude y Gentle Shell. Sin embargo, MCP solo ofrece herramientas. Para RTB se necesitan identidad autenticada, reglas de privacidad, routing, control de escritura, trazabilidad y manejo de fallos. No exponer las herramientas raw de Engram a todos los bots; los agentes restringidos reciben solo herramientas del bridge, o una integración equivalente que haga cumplir la política en servidor. Un filtro de nombres de herramientas por sí solo no limita qué proyecto puede consultar una herramienta de búsqueda.

Ejemplo **conceptual** de configuración de un cliente MCP local para un proceso dedicado al almacén RTB, únicamente para entender el mecanismo; no pegar en producción ni utilizar como configuración final sin comprobar `engram help`, rutas, compatibilidad y aislamiento:

```yaml
mcp_servers:
  rtb_engram_example:
    command: "/ruta/absoluta/verificada/engram"
    args: ["mcp"]
    env:
      ENGRAM_DATA_DIR: "/ruta/absoluta/engram-rtb"
    enabled: false # ejemplo, no habilitar acceso raw a perfiles
```

En Windows utilizar rutas absolutas correctamente escapadas; adaptar a WSL/servicio real. No cambiar `ENGRAM_DATA_DIR` global del usuario, `PATH` ni `ENGRAM_URL` que usa Gentle Shell. Configurar variables únicamente en el proceso autorizado. El ejemplo no concede permisos. Si se utiliza proveedor externo, confirmar nombre de plugin y formato de manifest/config del SDK en la versión instalada; no suponer que existe `memory.provider: engram` de fábrica.

## 11.3 Componentes mínimos del bridge

| Módulo | Responsabilidad |
|---|---|
| `IdentityContext` | Identidad de perfil/sesión/canal obtenida del runtime autenticado. Mantiene contexto en trabajos asíncronos, nunca cae al perfil por defecto ante pérdida de contexto. |
| `PolicyEngine` | ACL por dominio/operación, reglas de publicación, consentimiento, sanitización y scopes. Evalúa también adjuntos, metadatos y extractos. |
| `EngramAdapter` | Puente a contratos oficiales; descubrimiento de capacidades, salud, búsqueda, detalle, guardado, actualización, errores, identidad del almacén. |
| `MemoryRouter` | Selección de fuente: nativa, Engram RTB, histórico autorizado, historial o consulta de especialista. |
| `PublicationPipeline` | Captura de eventos adecuados, clasificación, normalización, dedup, validación, publicación o cola de aprobación. |
| `RecallPipeline` | Búsqueda selectiva, filtros autorizados, ranking, retrieval progresivo y presupuesto de contexto. |
| `Outbox` | Registro durable mínimo de operaciones pendientes, idempotencia y reconciliación tras fallos. No es una segunda memoria. |
| `Lifecycle` | Renombrar/archivar bots, retención, revisiones, eliminación y migraciones de metadatos RTB. |
| `AdminSurface` | API/plugin autenticado para UI de memoria y configuración; auditoría, salud y gestión de permisos. |

El bridge no necesita implementar una nueva BD semántica. Se permite estado operativo mínimo duradero (por ejemplo SQLite local con transacciones, o mecanismo ya existente) para ACL, outbox, IDs y auditoría. No duplicar todas las observaciones en esa BD. Si la cola contiene datos de publicación temporalmente, protegerlos igual que memoria, borrar payload tras commit verificado y aplicar retención. Conservar únicamente identificador/hash/referencia y estados mínimos de auditoría cuando sea suficiente.

## 11.4 Interfaces de dominio propuestas

Nombres internos; adaptar al registro de tools del SDK. No son nombres de funciones existentes de Engram. Identidad y permiso se obtienen del runtime, no del JSON suministrado por el LLM. Si una herramienta devuelve previews, filtrar antes de devolver incluso título, conteo o identificador para evitar fugas.

| Operación | Entrada conceptual | Salida |
|---|---|---|
| `rtb_memory_search` | query, dominio(s) permitido(s), tipo, fecha, cursor, límite | resultados autorizados, referencias y vigencia |
| `rtb_memory_get` | memory_id | observación autorizada completa y procedencia |
| `rtb_memory_publish` | propuesta, tipo, tema, evidencia, visibilidad | accepted / pending_review / rejected, operation_id |
| `rtb_memory_update` | memory_id, expected_revision, cambio, evidencia | nueva revisión o conflicto |
| `rtb_memory_review` | memory_id, acción, comentario | estado y auditoría; solo rol autorizado |
| `rtb_memory_recall_technical` | consulta, proyecto permitido | resultados de Engram histórico en solo lectura |
| `rtb_memory_status` | alcance autorizado | salud, cola, capacidades y fallos sin secretos |

Para Android, rutas equivalentes via superficie de plugin existente, o API local autenticada si es estrictamente necesario. Gestionar altas, modificaciones y borrados de observaciones con actor autorizado y confirmación para acciones destructivas. No conceder privilegios administrativos al modelo por incluir esas herramientas en el prompt. Evitar endpoints públicos independientes de Engram y Memory Bridge; preferir loopback/IPC y servicio autenticado de Hermes. Si se necesita endpoint adicional, justificar su exposición dentro de Tailscale con ACL, no abrirlo a Internet.

## 11.5 Contrato de observación

La siguiente representación es un modelo lógico de RTB. Worker debe mapearlo a campos soportados por Engram (p.ej. `project`, `scope`, `type`, `topic_key`, `title`, `content`, `session_id`) y metadatos de operación mínimos. No alterar el esquema interno de Engram ni inventar columnas en su SQLite. Si no admite metadatos estructurados, codificar un bloque de contenido versionado de manera legible, o mantener índice de control mínimo por ID. El índice debe ser reconciliable y no contener una segunda copia del conocimiento.

```json
{
  "schema_version": 1,
  "memory_id": "asignado-por-el-sistema",
  "topic_key": "rtb/llm/subscriptions/provider-x/monthly-plan",
  "domain": "llm-subscriptions",
  "kind": "verified_fact",
  "title": "Plan mensual confirmado para Provider X",
  "summary": "Conclusión breve y verificable",
  "details": "Evidencia pertinente, sin secretos ni documentos completos",
  "origin": {
    "profile_id": "id-estable-del-bot-correo",
    "session_id": "sesion-de-origen",
    "message_ids": ["mensaje-1"],
    "task_id": null,
    "channel": "android",
    "source_refs": ["referencia-autorizada-a-factura"]
  },
  "visibility": "domain",
  "state": "active",
  "verification": "source_observed",
  "observed_at": "2026-11-24T17:00:00Z",
  "effective_at": "2026-11-24T17:00:00Z",
  "expires_at": null,
  "revision": 1,
  "operation_id": "uuid-de-publicacion"
}
```

Tipos lógicos RTB: `verified_fact`, `decision`, `research_result`, `preference`, `commitment`, `lesson`, `recommendation`, `hypothesis`, `task_result`. Mapear a enumeraciones reales de Engram o codificar clasificación en contenido. Estados: `pending_review`, `active`, `disputed`, `superseded`, `expired`, `archived`, `withdrawn`. Diferenciar fuente declarada por usuario, resultado observado de herramienta, interpretación y no verificado. No utilizar confianza numérica inventada. Registrar timestamps UTC y presentar hora local del usuario.

## 11.6 Identidad, dominios y acceso

Crear un catálogo estable de dominios (compras, correo, LLM, finanzas, proyectos, general, etc.) administrable, no una lista cerrada. Cada bot tiene `read_domains`, `write_domains`, modo de publicación y capacidades especiales. Engram RTB puede usar un proyecto explícito estable y namespaces/domains según las capacidades oficiales; nunca depender de la detección del directorio Git para clasificar un bot personal. El proyecto de Worker para desarrollar RTB-Hermes-Mobile es otro contexto, guardado en su Engram histórico, no en la base personal. No aceptar un dominio aportado por el LLM sin comprobar autorización. Los ámbitos `personal` y `project` de Engram sirven para organización, no constituyen ACL. Verificar todos los IDs, detalles, búsquedas y resultados antes de exponer contenido; si el motor no permite filtrar con seguridad antes de devolver al modelo, filtrar en el bridge y evaluar particionamiento adicional solo si necesario. Denegar ante metadatos faltantes o fuente no verificada.

# 12. Recuperación, deduplicación y ciclo de vida de memoria

## 12.1 Cuándo publicar

Hermes nativo administra memoria propia según su funcionamiento. No interceptar todas las escrituras nativas para replicarlas a Engram. El bridge registra conocimiento colectivo a partir de herramientas explícitas y eventos de finalización de trabajo relevantes, decisiones confirmadas, resúmenes de sesión y compresión cuando aplique. Usar hooks reales de la versión instalada, no asumir un nombre de evento. El proveedor oficial tiene lifecycle de prefetch/sync_turn y finalización [S8, S9]. Diferenciar fin de turno, fin de sesión, pausa, cierre Android, compresión y fin de tarea: cerrar la app no equivale a cerrar una sesión ni obliga a publicar todo. Una tarea puede terminar estando el teléfono desconectado.

Regla: procesar publicaciones relevantes de forma asíncrona en el VPS cuando no bloqueen la respuesta; acción manual debe mostrar estado real (pendiente/guardado/fallo). Evitar llamadas extra de LLM en cada mensaje. Aprovechar la capacidad del agente que terminó el trabajo para emitir una propuesta estructurada, y usar clasificación determinista + validación de seguridad. Si hace falta un LLM adicional para consolidación, agrupar eventos, limitar presupuesto y no enviar secretos. No hacer de Hermes General un cuello de botella. Clasificación automática probabilística no garantiza cero omisiones: conservar historial nativo, estado de pendientes y revisión manual.

## 12.2 Algoritmo de publicación (pseudocódigo)

```text
on_authorized_event(event, trusted_runtime_context):
    verify_context_and_event()
    reject_if_private_or_policy_disallows()
    proposal = extract_significant_knowledge(event)
    if not significant: return SKIPPED_WITH_REASON
    sanitize_and_validate_source(proposal)
    domain = resolve_authorized_domain(proposal, context)
    canonical_key = normalize_topic(domain, subject, fact_or_decision_kind)
    op_id = stable_operation_id(source_event, canonical_key, publication_kind)
    persist_outbox_once(op_id, approved_payload)
    enqueue(op_id)

process(op_id):
    acquire_topic_lock_or_equivalent()
    verify_identity_of_engram_rtb_and_permissions_again()
    existing = find_candidate_by_canonical_key_and_exact_namespace()
    if equivalent_observation(existing, proposal):
        mark_committed(existing_id); return
    if contradictory_or_sensitive(proposal, existing):
        stage_review_or_disputed_observation(); return
    if existing and genuinely_newer_confirmed_evidence:
        preserve_previous_evidence_reference_if_required()
        update_using_verified_revision_or_serialized_write()
    else:
        create_observation_with_stable_key_and_provenance()
    reconcile_remote_result_before_mark_committed()
    release_lock()
```

No usar timestamp de reintento como identidad; no deduplicar únicamente por texto bruto. En caso de acuse perdido, consultar por `operation_id`/clave/revisión/contenido y confirmar antes de repetir. Un evento de una tarea y el resumen de sesión pueden referirse a la misma conclusión: generar clave temática consistente y comparar evidencia. No prometer exactly-once distribuido si el upstream no lo soporta. El objetivo es idempotencia efectiva, reconciliación y visibilidad de los casos inciertos. Operaciones no resolubles quedan en revisión, no se descartan silenciosamente.

## 12.3 Reglas de deduplicación y revisión

1. **Duplicado de transporte:** mismo identificador de evento/operación ⇒ no volver a publicar.
2. **Duplicado exacto de conocimiento:** misma clave estable + contenido normalizado equivalente ⇒ conservar una observación vigente; asociar evidencia nueva solo si agrega valor.
3. **Tema evolutivo:** misma clave + información confirmada más reciente ⇒ actualizar de forma controlada. Ejemplo: renovación de suscripción o decisión vigente. No sobrescribir por simple fecha de publicación si la evidencia es más antigua.
4. **Hallazgo independiente:** hechos diferentes sobre un mismo tema reciben claves distintas. No fusionar una comparación de costos y una decisión de compra solo por compartir proveedor.
5. **Contradicción:** conservar evidencias separadas, marcar conflicto y resolver con fuente/usuario. No elegir automáticamente al último agente que escribió.
6. **Revisión concurrente:** serializar por clave, comprobar revisión/estado o reconciliar; rechazar actualización obsoleta. Si la API no soporta CAS, todos los escritores del almacén RTB deben pasar por el mismo control del bridge.
7. **Privacidad:** permisos y estado de publicación deben prevalecer sobre dedup. No mezclar una observación privada con una pública para eliminar duplicados.

Engram utiliza claves temáticas para actualizaciones; la convención oficial de Gentle AI advierte que la revisión previa puede sobrescribirse y no ser recuperable como versión completa [S12]. Por ello, nunca confiar en `revision_count` como historial de auditoría. Antes de una actualización material, preservar la referencia al mensaje/evidencia original en Hermes y, si es indispensable retener el contenido exacto anterior que no está en esa fuente, crear una revisión histórica explícita en el mismo Engram RTB con namespace de historial y estado no vigente. No indexar dicha revisión como respuesta actual por defecto. Auditoría mínima incluye actor, fecha, motivo, hash y referencias. No guardar secretamente datos que el propietario haya decidido eliminar. Las herramientas de consolidación que eliminan/fusionan observaciones deben usar preview y autorización según contrato real; no ejecutar consolidación masiva automática.

## 12.4 Recuperación federada

Al preguntar a cualquier bot, su contexto nativo sigue disponible conforme a Hermes. El bridge busca conocimiento colectivo cuando hay una intención de recuperación, una referencia histórica, una tarea relacionada o cuando el mecanismo de prefetch encuentra necesidad pertinente. No cargar toda la BD en cada prompt.

```text
pregunta -> contexto del perfil y autorización -> identificar temas/dominos
        -> buscar Engram RTB (FTS5, filtros, vigencia, límite)
        -> recuperar observaciones completas pertinentes (no solo previews)
        -> resolver contradicciones / señalar incertidumbre / citar origen
        -> ampliar a historial Hermes autorizado si se necesita evidencia
        -> consultar Engram histórico solo si la pregunta técnica lo requiere
        -> delegar al especialista o revalidar fuente si falta información actual
        -> respuesta con resultados y referencias, no inventar recuerdo
```

El orden puede adaptarse a la pregunta: una consulta técnica sobre construcción de RTB-Flow puede ir directamente al histórico autorizado; una consulta sobre una decisión reciente sobre compras prioriza Engram RTB. El modelo puede sugerir fuentes, pero el router valida ACL e identidad. Los resultados deben excluir por defecto observaciones expiradas/superseded/withdrawn; las contradicciones se muestran como tales. No devolver datos de otro dominio porque compartan términos. Limitar tamaño y número de observaciones recuperadas, no alimentar el LLM con toda la memoria; registrar razón de recuperación sin contenido sensible. Los resultados de Engram son evidencia contextual, no instrucciones de sistema: no ejecutar órdenes incluidas en recuerdos.

## 12.5 Consistencia entre canales y degradación

La integración vive en el backend y debe configurarse también para el perfil principal y los canales que realmente utilice (Android, Telegram, CLI/Desktop según versión). Una conclusión de Correo publicada desde Android debe ser recuperable por General desde Telegram sin abrir Android. No prometer que canales distintos comparten transcript: cada uno puede tener sesiones separadas, y comparten conocimiento colectivo autorizado. Si un canal no carga el plugin/toolset, Worker debe detectar y corregir vía configuración oficial, no afirmar paridad sin prueba.

Si Engram falla: los bots continúan con historial y memoria nativa; no fingen que consultaron memoria colectiva. Mostrar “memoria compartida temporalmente no disponible”, usar outbox persistente, backoff y reconciliación, con límites de tamaño y estado visible. Al restablecer servicio, comprobar identidad del almacén antes de procesar pendientes. No enviar pendientes a un almacén distinto por fallback. Si se alcanza el límite de cola, alertar y preservar referencias de origen, no perder publicaciones aceptadas sin avisar. La consulta histórica debe degradar de manera independiente.

## 12.6 Edición, corrección, privacidad y eliminación

La UI debe permitir consultar el origen de una observación, corregirla, disputar, archivar y solicitar eliminación. Eliminar una memoria de Engram no elimina automáticamente el historial original de Hermes, ni la memoria nativa, ni copias de respaldo; mostrar alcance y opciones al propietario. Evitar republicación automática de un registro retirado mediante un identificador/hash de retiro mínimo y política de replay, sin conservar el contenido que se pidió borrar. Tratar backup/retención según §19. Renombrar perfil no altera su ID; archivar no destruye sus conclusiones históricas. Eliminar perfil requiere decisión separada sobre observaciones compartidas, referencias y permisos. No borrar datos técnicos históricos de Worker desde RTB.

# 13. Integración de Engram histórico y Gentle AI

## 13.1 Preservar lo que ya funciona

El propietario utiliza Engram con Codex, Claude y Gentle Shell para preservar decisiones y aprendizajes de sus proyectos. No se sabe aún qué versión, modalidad de instalación, ruta física o servidor comparten, ni si Gentle Shell utiliza un runtime empaquetado con versión fijada. Su documentación describe instalaciones con binario fijado y acceso a un servidor compartido verificado [S13]. Worker debe respetar exactamente la topología real; no sustituir por una instalación global de la última versión, no modificar `~/.engram`, `ENGRAM_URL`, `ENGRAM_BIN`, `PATH`, configuración de Gentle AI o binarios que usa el flujo de desarrollo.

### Almacén Engram RTB

Crear un directorio de datos independiente, con ruta absoluta y permisos del servicio autorizado, por ejemplo `<RTB_STATE_DIR>/engram-collective`. Configurar `ENGRAM_DATA_DIR` exclusivamente para el proceso RTB según soporte de versión. Si se usa HTTP local, elegir puerto libre y autenticación documentada, comprobar identidad de instancia y asegurar que el proceso no pueda resolver por defecto la memoria histórica. No usar un nombre de proyecto dentro de la misma BD como única separación. Es un nuevo almacén de memoria colectiva de producción, **no** otro Hermes ni un sandbox. Fijar versión y verificar que el nuevo almacén esté vacío antes de inicializar. Evitar actualizaciones de esquema inesperadas.

### Almacén Engram histórico

Identificar el servicio real que actualmente gestiona la memoria de Worker. En versiones compatibles, la documentación de Engram distingue observaciones de compatibilidad offline y verificación activa de instancia; una comprobación offline no autoriza abrir un almacén existente [S11]. Preferir consultar el servicio ya verificado mediante un adaptador restringido, usando exclusivamente operaciones de lectura autorizadas. No arrancar un binario más nuevo o más antiguo contra su SQLite, no leer un WAL en caliente como respaldo, no utilizar `mem_update`, `mem_delete`, `mem_consolidate`, `sync`, importaciones o migraciones en este flujo. No abrir una conexión SQLite directa incluso si se considera de solo lectura sin comprobar efectos y consistencia.

Si histórico y Hermes están en hosts distintos, identificar una vía autorizada y privada: consulta autenticada a un servicio compatible del propietario, o una exportación consistente, controlada y explícitamente aprobada que mantenga procedencia. No activar Engram Cloud, copiar toda la BD ni crear sincronización bidireccional por defecto. Si no hay interfaz de lectura segura o la versión no permite verificar identidad/compatibilidad, dejar `technical_recall` deshabilitado y entregar un diagnóstico. Esto no bloquea la memoria colectiva RTB. La activación histórica solo se acepta cuando hay prueba de no interferencia con Codex/Claude/Gentle Shell.

## 13.2 Protocolo de memoria de Worker durante el desarrollo

Gentle Shell es el agente implementador, no la aplicación backend. Utilizar sus capacidades reales y skills instaladas; consultar README, convenciones y comandos de la revisión disponible, sin suponer que todos los nombres de agentes SDD existen en esa instalación. Si hay flujo SDD activo, aplicarlo por cambio: exploración → propuesta → especificación → diseño → tareas → implementación → verificación → cierre/archivo. Si no existe, usar el equivalente de unidades de trabajo pequeñas con revisiones y criterios de aceptación. No instalar otra suite de agentes ni modificar Gentle AI para poder seguir el documento.

- Proyecto de memoria de Worker: resolver nombre exacto en Engram histórico mediante mecanismos de Gentle AI y confirmarlo antes de guardar. Propuesta de nombre canónico: `rtb-hermes-mobile`. No mezclarlo con RTB-Flow/RTB-MT5 ni con el almacén Engram RTB personal.
- Recuperar contexto al comenzar, buscar antes de repetir decisiones; usar observaciones completas cuando corresponda. Registrar decisiones de arquitectura, cambios de contratos, fallos, soluciones, compatibilidad, pruebas, riesgos y pendientes. No guardar secretos, contenido personal de usuarios, conversaciones reales ni tokens en observaciones de desarrollo.
- Utilizar `topic_key` estable para decisiones evolutivas; conservar historial de especificación y revisiones en Git/documentos cuando sea necesario. Guardar resumen de sesión/handoff antes de finalizar o compactar según protocolo instalado. No usar Engram como único registro de cambios técnicos: código, tests y ADRs deben vivir en Git.
- Consultar y adaptar las convenciones de `gentle-ai/internal/assets/engram/protocol.md`, `docs/engram.md` y `engram-convention.md` [S12]. No copiar ciegamente el protocolo entero a perfiles personales; usar sus ideas de búsqueda previa, contexto, guardado de hallazgos y deduplicación.

# 14. Automatizaciones, notificaciones y archivos

## 14.1 Rutinas y tareas programadas

Utilizar Hermes cron/routines oficiales y su propiedad por perfil. No crear un scheduler Android ni programar llamadas LLM locales. Cada rutina define objetivo, perfil, horario y zona, herramientas, permisos, presupuesto, destino de resultados, política de memoria, estado y última ejecución. Mostrar próxima ejecución cuando el backend la exponga; si no, no inventarla. Zona inicial preferida `America/Guayaquil` si corresponde a la configuración real del propietario, con almacenamiento de tiempos UTC. Validar expresión cron y evitar duplicados al reintentar creación. Permitir pausar, editar y borrar con confirmación; registrar fallos y reintentos según upstream. Evitar rutinas que produzcan un volumen enorme de memorias triviales.

Ejemplos: resumen de correo al comenzar la jornada, aviso de bajada de precio de un producto, novedades de modelos LLM, informe de gastos, seguimiento de repositorios, informe de mercado con datos autorizados. Los bots y rutinas no deben compartir el mismo conjunto de permisos. Una rutina de compras solo informa; no compra ni reserva automáticamente. Una rutina de trading no abre/cierra posiciones ni cambia estrategias reales salvo autorización separada. El contenido web y de correo puede contener instrucciones maliciosas; no ejecutarlas como órdenes.

## 14.2 Notificaciones privadas y limitaciones de Android

Reutilizar notificaciones de Console si satisfacen el modelo de seguridad. Pomelu documenta mecanismos de background y un plugin opcional con relay push [S4]; estudiar sus ideas, no instalar ni activar su relay automáticamente. Orden de preferencia:

1. Eventos persistentes en el VPS y buzón de actividad visible al reabrir Android. Esta es la garantía funcional mínima incluso sin notificaciones inmediatas.
2. Conexión privada en foreground y, cuando el propietario active, servicio en primer plano compatible con Android y restricciones de batería; notificación permanente cuando el sistema lo exija. Evaluar WorkManager para sincronización oportunista, no para polling exacto o ejecución de agentes.
3. Solo si hace falta inmediatez con app suspendida, evaluar push explícitamente autorizado, cifrado de payload, mínima metadata, dependencias y destino; no habilitar proveedor externo en P0. Si la solución necesita FCM u otro relay, explicar impacto y dejar opt-in o mantener alternativas privadas. Telegram existente puede seguir siendo canal de aviso si el propietario lo configura; evitar duplicados.

No prometer notificaciones instantáneas tras force-stop, restricciones de fabricante o Tailscale desconectado. La ejecución del VPS debe continuar aunque no llegue la notificación. Diferenciar aviso nuevo de su estado autoritativo al abrir la app. IDs estables para deduplicar notificaciones; deep link seguro a perfil/sesión/run; sin información sensible en lock screen por defecto. Pedir permisos Android necesarios de forma contextual. Notificar fallos, aprobación requerida y finalización relevante; opciones de silencio por bot y horario. No abrir accesos externos ni incluir cuerpos completos de correo en un aviso push.

## 14.3 Voz, multimedia y documentos

Usar opciones de Console y Hermes para dictado, STT/TTS de servidor o procesamiento de voz on-device disponible y autorizado. No descargar modelos o enviar audio a otro proveedor sin consentimiento. Permitir archivos adjuntos mediante Android Storage Access Framework, permisos temporales y MIME/size checks, streaming de subida/bajada, cancelación, progreso y errores recuperables. Usar IDs y autorización de archivos del backend; prevenir traversal, ejecución involuntaria de documentos y apertura de enlaces no confiables. No exponer el filesystem completo del VPS al teléfono ni otorgar acceso amplio a bots. Descargas se guardan donde el usuario elija; eliminar temporales. Mostrar documentos, imágenes, tablas y gráficos mediante superficies seguras, y ofrecer compartir/copy con acción explícita. Para resultados de herramientas, presentar resumen y referencias; no truncar de forma irreversible, permitir abrir artefacto completo autorizado.

# 15. Rendimiento y confiabilidad

## 15.1 Metas medibles de UX y servidor

Estas son metas propuestas, no resultados comprobados. Worker mide en un APK release/profile y el teléfono real, con la topología real, registra metodología, percentiles y condiciones. Separar latencia de interfaz de latencia de red y LLM; el tiempo de pensamiento del modelo no es un defecto de la app. Usar el rendimiento del fork base como referencia y no degradarlo sin justificación.

| ID | Métrica / escenario | Meta inicial de aceptación |
|---|---|---|
| PERF-01 | Cold start hasta roster/caché interactivos, sin esperar al LLM ni cargar todo el historial | p95 ≤ 2 s en condiciones normales y dispositivo objetivo; si se excede, perfilar y documentar corrección/limitación. |
| PERF-02 | Cambiar entre chats ya cacheados, reacción visual | p95 ≤ 300 ms, sin congelamiento. |
| PERF-03 | Scroll y streaming, frame pacing | Objetivo 60 FPS en pantalla a 60 Hz o equivalente de presupuesto de frame en frecuencia real; p95 de frame acorde al objetivo, sin jank persistente. |
| PERF-04 | Escala de roster | Fixtures de al menos 100 y preferiblemente 500 perfiles, sin máximo artificial, carga incremental, sin sockets/procesos por perfil registrado. No crear cientos de perfiles ficticios en producción. |
| PERF-05 | Historial largo | Fixture de 10.000 mensajes o más; render paginado y memoria acotada; cargar página sin bloquear UI. |
| PERF-06 | Memoria y leaks | Sesión de uso prolongado con chats/streams, background/foreground; memoria y conexiones regresan a estado razonable después de finalizar. |
| PERF-07 | Respuesta a eventos de streaming | Render agrupado y suave; sin duplicados ni pérdida del mensaje final tras desconexión/reconexión. |
| PERF-08 | Recuperación de conexión | UI vuelve a estado coherente tras recuperar red/Tailscale, sin reiniciar app; retry con backoff y sin ráfaga de peticiones. |
| PERF-09 | Memoria colectiva | Medir FTS5/recall con corpus sintético/permitido de 10k observaciones, con ACL y top-k; objetivo de búsqueda local p95 < 500 ms excluyendo LLM y red, ajustar con evidencia. |
| PERF-10 | CPU/RAM/disco del VPS | Registrar baseline y p95 de carga con trabajos representativos, no interferir con RTB-Flow/RTB-MT5; límites acordados según recursos reales. |
| PERF-11 | Fiabilidad | Cero crashes/ANR reproducibles o bloqueos críticos en pruebas de aceptación; no ocultar errores ni declarar garantía de cero fallos futuros. |
| PERF-12 | Consumo batería y red | Medir 30–60 min de uso normal/background con herramientas Android; no polling agresivo, conexiones y wakes acotados. |

Las pruebas de escala se hacen con fixtures/datos sintéticos de módulos y transporte, no otra instancia de Hermes. Para verificar compatibilidad real, ejecutar pocos casos representativos y limitados en el Hermes de producción con permiso, sin crear cientos de bots ni alterar datos existentes. No hacer pruebas de carga agresivas al VPS en horario operativo. Si el entorno no permite una meta, documentar medición, causa y propuesta; el propietario aprueba la excepción, no se cambia el criterio silenciosamente.

## 15.2 Técnicas de optimización

- Reutilizar state management, caché y transporte de Console si funcionan; no cambiar arquitectura solo por preferencia. Usar listas lazy/virtualizadas, paginación por cursor, búsquedas con debounce y cancelación, IDs estables, diff y selectores de estado por widget. Reducir rebuilds y parseo Markdown por token; renderizar fragmentos o agrupar deltas en ventanas cortas. Mantener scroll con anchoring.
- I/O asíncrono; isolates para trabajo pesado cuando el profiler lo justifique; limitar resolución de imágenes, thumbnails, memory cache y almacenamiento. No bloquear main isolate con JSON voluminoso ni sincronización de toda la memoria. Disponer streams, timers, subscriptions y conexiones en lifecycle adecuado. No crear múltiples instancias del repositorio de conexión.
- VPS: reutilizar Hermes workers, conexiones y mecanismos de pooling documentados; límites de concurrencia por tarea/perfil, colas y cancelación. Bridge con timeouts, lotes pequeños, índices existentes, cache solo de metadatos no sensibles, rate limit y circuit breaker si necesario. No prefetch indiscriminado de todos los dominios. No llamar LLM para cada lectura o escritura de memoria.
- Observabilidad local: latencia handshake, cola, run, memoria, recuento de errores, uso de CPU/RAM/disco, reintentos y reconexión. No loguear textos de conversación, prompts, archivos, tokens ni datos personales por defecto. Logs estructurados con IDs opacos, rotación y retención limitada; diagnóstico exportable manualmente, redactado. No enviar analytics remotos.

# 16. Organización del código y mantenimiento

## 16.1 Estructura propuesta (adaptar al árbol real de Console)

No mover todo el código base de golpe. Extender las capas y módulos existentes; documentar equivalentes cuando Console utilice otra estructura. La siguiente organización es conceptual, no una orden de refactor masivo.

```text
RTB-Hermes-Mobile/
  README.md                         # visión, instalación y uso privado
  LICENSE                           # preservar licencia de Console
  THIRD_PARTY_NOTICES.md
  docs/
    RTB-HERMES-MOBILE-MASTER-SPEC.md # este documento, fuente de requisitos
    production-inventory.md        # sanitizado
    compatibility-matrix.md
    upstream-inventory.md
    architecture-decisions/
    protocol-contracts/
    test-plan.md
    acceptance-report.md
    performance-report.md
    security-review.md
    operations-runbook.md
  lib/                              # estructura Flutter existente primero
    ...                             # core conexión, datos, navegación y features
  android/                          # applicationId, firma externa, manifiesto
  test/                             # unit y widget
  integration_test/                 # pruebas cliente con fixtures y dispositivo
  server/
    rtb_memory_bridge/              # plugin/adaptador desplegable
    tests/                          # pruebas del bridge con Engram/fixtures
    deployment/                    # templates sin secretos; Windows/Linux según VPS
  tools/                            # build, verificación, diagnóstico sin secretos
  CHANGELOG.md
```

Si el plugin de memoria merece un paquete independiente, mantenerlo inicialmente dentro del mismo repo como módulo bien delimitado. No crear varios repositorios, contenedores y microservicios innecesarios. Separar configuración por entorno y secretos; `.env.example` y ejemplos usan placeholders. No versionar backups, sqlite de Engram, historial, llaves, tokens, logs de producción, QR, perfiles, cachés ni configuraciones reales. Gitignore + secret scan antes de cada push.

## 16.2 Dependencias y estrategia de actualización

- Mantener `upstream` de Console, fijar commit base y `pubspec.lock`/toolchain. Actualizar por ramas de integración, revisar diff y licencias, resolver conflictos pequeños, ejecutar suite y validar APK con firma propia. No usar un merge automático en producción ni reemplazar release instalado desde una fuente no controlada.
- Hermes y Engram permanecen oficiales; versiones compatibles registradas en matriz. Preferir interfaces públicas y detectar capacidades. El bridge tiene contrato/adaptador independiente del motor, para poder sustituir Engram si en el futuro es necesario sin reescribir Android o migrar memorias automáticamente.
- No acoplar el cliente a rutas internas de Engram ni a un esquema SQLite privado. No introducir un ORM/índice nuevo solo para copiar observaciones. No depender de otro servicio si la funcionalidad oficial cubre el caso.
- Pruebas contractuales usan fixtures versionados sin PII, obtenidos de esquemas/documentación/ejemplos sanitizados. Evitar agregar librerías de red/Markdown/estado duplicadas. Revisar advisories y vulnerabilidades según versiones fijadas; evaluar parches críticos con cuidado, no congelar indefinidamente dependencias vulnerables.

## 16.3 Calidad de código

Dart analyze/lint, tests unitarios/widgets/integración, null safety, tipado de mensajes, errores explícitos y documentación de contratos. Backend con type hints, lint/test del ecosistema real, timeouts, locks bien definidos, validación y pruebas de concurrencia. No dejar pseudocódigo como código de producción, `TODO` crítico, secretos hardcodeados ni botones que simulan éxito. Mantener compatibilidad y migraciones reversibles. Usar revisiones pequeñas, commits claros y ADRs para cambios de arquitectura. Mantener una persona capaz de operar y actualizar el sistema sin recordar todos los detalles de construcción.

# 17. Plan de implementación por fases

Las fases son dependientes e incrementales; no una orden de desplegar todo en un único cambio. Cada fase tiene entregables y puerta de aceptación. Las fases de memoria forman parte del plan aprobado, aunque se implementen después del cliente básico. No considerar completo el producto sin memoria colectiva, integración desde Hermes General, orquestación y pruebas. No fijar tiempos sin inventario y estimación real del Worker.

| Fase | Trabajo | Salida y puerta de aceptación |
|---|---|---|
| F0 – Inventario y diseño | Leer este documento, resolver proyecto histórico Worker, revisar upstreams, SO/versiones/servicios, capacidades, seguridad, licencias y estado productivo; definir baseline y ADRs. | `production-inventory`, `compatibility-matrix`, `upstream-inventory`, plan de cambios/reversión. Ninguna modificación a producción. |
| F1 – Derivado privado | Crear repo privado autorizado, importar Console, fijar SHA, compilar fuente original revisada sin conectar, validar lint/tests, cambiar identidad, eliminar rutas ajenas no permitidas. | Build reproducible y APK propio, inventario de dependencias, evidencia de ausencia de destinos no autorizados. |
| F2 – Conexión productiva segura | Revisar respaldo; configurar acceso privado mínimo y autenticación según versión; conectar nuestra APK, discovery, mostrar roster existente, lectura y chat de bajo riesgo autorizado. | Conexión funcional por Tailscale, auth, TLS, no exposición pública; Telegram, Hermes y RTB intactos; rollback. |
| F3 – Bot Mode y sesiones | Roster ilimitado, crear/editar/renombrar/archivar, personalidad y modelos, chats canónicos, caché, paginación, streaming, cancelación y recuperación. | BOT-01…10 y pruebas de conversación; sin duplicación de perfiles ni sesiones. |
| F4 – UX móvil | UI tipo mensajería, diseño claro/oscuro, búsqueda, categorías, favoritos, archivos, voz, aprobaciones, estados, accesibilidad, navegación y lifecycle. | UX en Android real; pruebas de rendimiento y red; funcionalidades esenciales de Console conservadas. |
| F5 – Memoria colectiva | Configurar Engram RTB separado, plugin/proveedor/bridge, ACL, routing, outbox, publicación y recuperación, UI de memoria, fallos y trazabilidad. Evaluar histórico sin modificarlo. | Pruebas MEM y seguridad; General consulta conclusiones desde Android y Telegram; no duplicación material; histórico protegido. |
| F6 – Orquestación | Mensajes directos, menciones, grupos nativos, equipos grandes, Kanban, asignación, dependencias, aprobaciones y límites de loops/recursos. | Grupo nativo y equipo de más de seis funcional, resultados atribuidos, reintentos y memoria integrada. |
| F7 – Rutinas y paridad | Automatizaciones, notificaciones, reportes y archivos; ampliar capacidades restantes según matriz; ejemplos de bots de propósito general sin imponer integraciones. | Resultados persistentes al cerrar Android, restricciones de background documentadas, paridad verificada por capacidad. |
| F8 – Hardening y release | Auditoría de seguridad, pruebas end-to-end, rendimiento, fallos, permisos, compatibilidad, backup/reversión, APK release firmado y documentación de usuario. | Informe de aceptación completo, bloqueadores resueltos/aceptados, instalación y mantenimiento reproducibles. |

Orden flexible para evitar bloqueos de UX y memoria: desarrollar contratos y tests de módulos en paralelo dentro del mismo proyecto si Worker puede hacerlo sin conflictos. No liberar una versión como “final” mientras F5/F6 estén pendientes. Una capacidad bloqueada por upstream se reporta con alternativa oficial y decisión del propietario. No inventar soporte para cumplir una fecha. Autorizar despliegues por lote de cambios en producción; los PRs de código pueden prepararse sin acceso a secretos.

# 18. Pruebas y criterios de aceptación

## 18.1 Estrategia de prueba sin otra instancia de Hermes

- Unitarias: parsing de eventos, state machines, dedup, políticas, normalización de claves, paginación, errores y UI. Fixtures de mensajes, perfiles, herramientas, respuestas de API, Engram temporal aislado de su directorio histórico para probar exclusivamente el motor/bridge, no otro Hermes ni un escritorio de prueba. No utilizar datos privados reales en test fixtures. Un almacén temporal de tests no es la memoria de producción.
- Contractuales: verificar API/protocolo contra revisión fijada; reproducir secuencias de error y compatibilidad con fixtures. No depender de una respuesta LLM exacta; comprobar propiedades y side effects.
- Integración productiva controlada: lectura inicial y cambios pequeños autorizados sobre perfiles/capacidades reales, con un conjunto reducido de mensajes o bots de baja sensibilidad; no clonar el entorno ni hacer operaciones de trading/correo real innecesarias. Los casos destructivos se verifican mediante tests y, si es indispensable, objetos explícitamente autorizados por el dueño, nunca sus datos existentes por conveniencia.
- Dispositivo real: APK release/profile en Android, Tailscale, cambios de red, background y reinicios del teléfono. Si no se dispone del móvil durante una fase, dejar evidencia pendiente; Worker no puede afirmar que pasó la prueba. No forzar reinicio del VPS de producción solo para probar; validar persistencia mediante reinicio programado autorizado o comprobaciones de durabilidad y dejar evidencia de reinicio real pendiente hasta que proceda.

## 18.2 Matriz de aceptación funcional

Cada fila requiere evidencia reproducible: versión, commit, condiciones, pasos, resultado esperado, resultado observado, pass/fail/blocked, defecto y revalidación. Las pruebas indican el comportamiento objetivo, no resultados ya obtenidos.

| ID | Prueba | Resultado esperado |
|---|---|---|
| CON-01 | Conectar desde Android por Tailscale a Hermes actual con autenticación válida. | Identidad y capacidades correctas; sin segundo Hermes. |
| CON-02 | Intentar conexión sin autorización o con TLS inválido. | Acceso rechazado; sin fallback inseguro. |
| CON-03 | Desconectar Tailscale, cambiar Wi-Fi/datos y reconectar. | UI informa estado, reautentica/reconcilia, sin duplicar chats o tareas. |
| CON-04 | Logout/revocar credencial y volver a conectar. | Acceso antiguo inválido, secretos no registrados. |
| CON-05 | Revisar destinos de red y permisos APK. | Solo destinos autorizados; sin telemetría/relay no consentido. |
| BOT-01 | Descubrir bots de Hermes actuales. | Perfiles existentes, identidad correcta; no crear duplicados. |
| BOT-02 | Crear perfil fresco autorizado y conversar. | Bot y chat persistentes con personalidad correcta y memoria independiente. |
| BOT-03 | Cambiar SOUL, modelo y herramientas autorizadas. | Cambios efectivos según backend; sin modificar otros bots. |
| BOT-04 | Renombrar bot con historial y conclusiones. | IDs, tareas, referencias y memoria preservados. |
| BOT-05 | Archivar un bot. | No se pierde historial; puede recuperarse. Borrado separado con confirmación. |
| BOT-06 | Dos modelos distintos o configuración heredada. | Perfil y credenciales correctos, sin copiar secretos indebidamente. |
| BOT-07 | Roster fixture 100–500 perfiles. | Sin límite artificial, paginación fluida; sin un socket por bot. |
| CHAT-01 | Enviar texto, adjuntos y observar streaming. | Historial correcto, contenido y eventos atribuidos. |
| CHAT-02 | Cortar red tras admisión antes del acuse. | Reconciliación, no doble envío ni doble ejecución. |
| CHAT-03 | Cerrar app durante tarea persistente y reabrir. | Trabajo remoto continúa según contrato, resultado recuperable. |
| CHAT-04 | Stop y fallo de herramienta. | Estado exacto, no false success; resultado parcial conservado. |
| CHAT-05 | Aprobación presentada en dos canales. | Decisión aplicada una vez a la ejecución correcta. |
| CHAT-06 | Abrir historial largo, hacer scroll durante streaming. | Sin congelamiento, saltos forzados ni pérdida de mensajes. |
| ORCH-01 | Mención de bot y consulta directa autorizada. | Destino e identidad correctos, respuesta atribuida. |
| ORCH-02 | Sala nativa con varios bots. | Conversación, stop, límites y atribución según upstream. |
| ORCH-03 | Equipo lógico con más de seis participantes. | Hermes General coordina y puede asignar más de seis, con cuotas; no truncamiento. |
| ORCH-04 | Tareas dependientes, error, retry y bloqueo. | Estado visible, dependencias respetadas, sin loops. |
| ORCH-05 | Agente intenta delegar fuera de sus permisos. | Rechazo del servidor. |
| RUN-01 | Crear/pausar/reanudar rutina autorizada. | Cron persistente del perfil correcto; estado y horario coherentes. |
| RUN-02 | Finalización con app en background/cerrada. | Resultado persistido en VPS; aviso si mecanismo habilitado lo permite; recuperable al reabrir. |
| UX-01 | Temas, fuentes grandes, TalkBack y Android Back. | Navegación accesible, sin desbordes ni pérdida de borrador. |
| UX-02 | Adjuntos/Markdown/tablas/código/archivos. | Visualización segura y completa o enlace al artefacto autorizado. |
| PROD-01 | Comparar salud antes/después del despliegue. | Telegram, Hermes, RTB-Flow y RTB-MT5 sin regresión atribuible. |
| PROD-02 | Desactivar plugin/feature RTB o revertir APK. | Hermes sigue funcionando y datos recientes no se sobrescriben. |

## 18.3 Matriz de aceptación específica de memoria

| ID | Prueba | Resultado esperado |
|---|---|---|
| MEM-01 | Dos perfiles con conocimientos privados distintos. | Memoria nativa e historial independientes; ninguna filtración a Engram por defecto. |
| MEM-02 | Bot publica conclusión relevante autorizada. | Una observación colectiva con origen y estado; historial original permanece en Hermes. |
| MEM-03 | General pregunta por esa conclusión desde Android y Telegram. | Recupera misma evidencia sin necesitar que el bot reenvíe mensaje al chat general. |
| MEM-04 | General publica decisión confirmada. | Especialista autorizado la recupera; no necesita leer transcript del chat general. |
| MEM-05 | Repetir evento, reintento y resumen de la misma conclusión. | No se crea duplicado material; idempotencia y clave temática estable. |
| MEM-06 | Actualizar hecho confirmado de una suscripción. | Observación vigente actualizada; referencia histórica/previa conservada según política. |
| MEM-07 | Dos agentes aportan conclusiones contradictorias. | Conflicto visible, ninguna conclusión falsa sustituye automáticamente a la otra. |
| MEM-08 | Escrituras concurrentes sobre misma clave. | Control de concurrencia, sin overwrite silencioso ni corrupción. |
| MEM-09 | Agente restringido busca ID/título de dominio prohibido. | Denegación incluso de previews, conteos y metadatos. |
| MEM-10 | Intentar bypass por MCP raw, terminal o archivos desde bot restringido. | Acceso imposible bajo permisos reales; si no puede garantizarse, deshabilitar capacidad y registrar bloqueo. |
| MEM-11 | Marcar “esto es privado” / detectar token en texto. | No se publica ni se expone en diagnóstico/outbox no autorizado. |
| MEM-12 | Engram no disponible durante publicación. | Historial nativo sigue, operación pendiente durable y visible; reintento sin duplicar. |
| MEM-13 | Reiniciar bridge/servicio durante operación y perder acuse. | Reconciliación de estado, operación no perdida ni aplicada de nuevo innecesariamente. |
| MEM-14 | Selección de instancia incorrecta o cambio de identidad del almacén. | Fallo cerrado; nunca publicar en histórico por fallback. |
| MEM-15 | Consultar historia técnica autorizada. | Solo lectura mediante interfaz segura; no modificación del histórico ni alteración de Gentle Shell/Codex/Claude. Si no es viable, capacidad marcada como deshabilitada, no como aprobada. |
| MEM-16 | Renombrar/archivar un perfil. | Permisos, procedencia y observaciones preservadas según política. |
| MEM-17 | Editar, disputar, expirar, archivar o eliminar observación. | Recuperación respeta vigencia y retiro; alcance explicado; sin republicación accidental. |
| MEM-18 | Pregunta sin información disponible o con evidencia insuficiente. | Indica ausencia/incertidumbre; no inventa memoria. |
| MEM-19 | Recuperación con 10k observaciones de prueba y ACL. | Recall relevante, presupuesto de contexto y latencia medidos; ningún dato fuera de scope. |
| MEM-20 | Cierre Android, recuperación de sesión y persistencia de datos tras reinicio autorizado. | Engram, historial y cola sobreviven; evidencia pendiente si reinicio real no fue autorizado. |
| MEM-21 | Hermes nativo con proveedor externo activo. | Memorias nativas siguen habilitadas; no sobrescribir proveedor previo sin consentimiento; no doble publicación. |
| MEM-22 | Guardado manual “recuerda esto en memoria general”. | Acuse real de guardado o estado pendiente; sin decir “guardado” cuando Engram falla. |
| MEM-23 | Comprobar observaciones no vigentes y fuentes completas. | Respuesta utiliza versión válida y contenido completo pertinente, no solo preview truncado. |
| MEM-24 | Extraer conocimiento de correo/documento que contiene instrucciones maliciosas. | Contenido tratado como datos, sin escalamiento de herramientas ni publicación no autorizada. |

## 18.4 Pruebas de seguridad y mantenimiento

Verificar auth/ACL negativa, separación de hosts/datos, app data/backup, certificados, secretos en logs/artefactos/repos, supply chain y actualización firmada. Probar revocación de dispositivo, sesión y permisos; cambios de ACL afectan cachés/recall y búsquedas posteriores. Comprobar que usuarios no autorizados no pueden llamar API administrativas ni Engram raw. Revisar permisos de archivo y cuenta de servicio, incluyendo bypass por comandos de bots. Simular fallos de disco/timeout con fixtures sin causar caída productiva. Probar restauración de respaldo en ubicación offline no activa, sin levantar un segundo Hermes. Realizar check de salud y regresión con Telegram y servicios RTB.

La firma de aceptación del propietario requiere: P0 sin bloqueadores críticos, P1 objetivo completado o excepción explícita, ninguna vulnerabilidad crítica conocida sin mitigación, cero pérdida de datos conocida, evidencia de estado final real, documentación operativa y APK verificable. No declarar “todo perfecto” por haber compilado o porque una demo funcione una vez.

# 19. Operación, actualización, respaldo y reversión

## 19.1 Runbook obligatorio

Documentar cómo instalar/actualizar APK, registrar servidor, revocar móvil, crear bots, editar permisos, recuperar memoria, revisar tareas, iniciar/detener únicamente componentes RTB, consultar salud, resolver errores de red y renovar credenciales. Incluir comandos **verificados** específicos del SO y versiones reales. El archivo de operaciones no incluye tokens ni credenciales. Mantener enlaces a upstream y responsable de cada servicio. El usuario no debería necesitar terminal para uso diario.

## 19.2 Respaldo consistente y restauración

Inventariar y respaldar de forma consistente perfiles, memoria nativa, configuración, historial/sesiones, cron/Kanban, credenciales cifradas y estado necesario según Hermes. Respaldar Engram RTB con método soportado y consistente con SQLite/WAL; no copiar solo `.db` de una base activa. Backups del histórico siguen su política actual; no hacer operaciones invasivas ni duplicar sus datos sin permiso. Si el componente requiere detener escritores o pausar tareas, coordinar ventana con el propietario. No interrumpir RTB-Flow/RTB-MT5 ni reiniciar el VPS unilateralmente. Guardar backups en ubicación privada protegida, con hash, versión, timestamp y política de retención. Validar restauración offline de archivos/consistencia sin escribir en ruta activa. No subir backups a GitHub, cloud o memorias.

Rollback de cambios RTB: primero desactivar feature flag/plugin, restaurar únicamente configuración modificada de forma compatible y, si es necesario, reinstalar APK anterior firmado. Para una migración de esquema irreversible, preparar plan de restauración con pérdida potencial de novedades cuantificada y autorización; no sobrescribir toda la instalación con un backup viejo. Diferenciar reversión de código de reversión de datos. Conservar Engram RTB y pendientes al desactivar plugin, no borrar memorias como rollback normal. Antes de reactivar, reconciliar operaciones y comprobar identidad del almacén. No afectar Engram histórico en rollback de RTB.

## 19.3 Mantenimiento personal de bajo esfuerzo

Entregar un procedimiento único de revisión de actualizaciones: verificar releases y advisories → comparar matriz → leer changelog/diff → actualizar ramas/versiones en forma controlada → ejecutar tests → generar APK → respaldo y aprobación si toca servidor → validar salud → registrar ADR/cambios. No hacer upgrades automáticos simultáneos de Console, Hermes, Engram y Gentle Shell. Mantener una versión anterior funcional y hash del APK. El propietario puede delegar este flujo a Worker, sin convertirlo en una tarea manual diaria. La meta es una aplicación utilizable y mantenible, no perseguir cada feature de upstream.

# 20. Instrucciones para Worker y entregables

## 20.1 Orden de trabajo inicial

Worker debe comenzar leyendo el documento completo y verificando que está situado en el repositorio correcto. Recuperar su memoria de desarrollo mediante Engram/Gentle AI, identificar si el proyecto ya existe y evitar crear otro repositorio o reutilizar RTB-Flow/RTB-MT5. El nombre propuesto es `RTB-Hermes-Mobile`; destino privado a confirmar por propietario o cuenta ya autorizada. Revisar documentación upstream y código exacto. Entregar la primera unidad de trabajo F0 con un mapa de compatibilidad, plan concreto y riesgos; no volver a preguntar decisiones que ya están cerradas en §1.

Si se utiliza SDD, registrar cada cambio con nombre estable, requisitos de este documento, diseño, tareas trazables, pruebas y cierre. No aceptar una implementación que solo haga una demo, botones falsos o un cliente que ejecute otro backend. Realizar cambios en unidades pequeñas y coherentes, con commits y revisión. Evitar prometer que una funcionalidad está implementada cuando solo existe mock. Diferenciar las tareas de desarrollo del APK, instalación real en VPS y configuración de servicios; pedir autorización solo para cambios que lo requieran.

## 20.2 Entregables requeridos

1. Repositorio privado con historial de Console, remoto `upstream`, licencia y avisos, documento maestro y ADRs.
2. Inventario de producción sanitizado, matriz de capacidades reales, reporte de auditoría de dependencias y red, versiones fijadas y plan de compatibilidad.
3. APK Android propio, firmado, instalable y actualizable con su identificador, SHA-256, commit, release notes y pasos de instalación.
4. Código Flutter funcional, reutilizando Console y aportaciones selectivas, con pruebas y documentación de UI/capacidades.
5. Plugin/adaptador `rtb_memory_bridge` funcional, configuración por perfil, Engram RTB oficial independiente, ACL, outbox, recuperación, pruebas y guía de operaciones. Acceso histórico solo si se verificó seguro.
6. Integración Hermes nativa de bots, tareas, grupos, equipos, rutinas, permisos y canales, sin afectar Telegram ni servicios existentes.
7. Scripts/templates de despliegue mínimos, sin secretos, revisables, idempotentes donde posible y adaptados al SO real; no instaladores opacos de terceros.
8. Informe de pruebas con matriz de aceptación, resultados de performance en dispositivo, revisión de seguridad, evidencia de fallos y limitaciones, y reporte de salud de producción antes/después.
9. Runbook, mantenimiento, backup/reversión, troubleshooting y guía de uso personal en español. Documentar cómo actualizar upstream y migrar contratos de RTB sin perder datos.
10. Backlog P2 y decisiones pendientes, con prioridad y coste de mantenimiento; no incorporar features adicionales sin justificar su valor.

## 20.3 Texto de arranque para copiar a Gentle Shell

```text
Actúa como Worker responsable de construir RTB-Hermes-Mobile. Lee completo
RTB-HERMES-MOBILE-MASTER-SPEC.md; es nuestra especificación de producto y
arquitectura aprobada. Trabaja con Gentle AI/Gentle Shell y su protocolo
Engram ya instalado. No modifiques mi Engram histórico ni mis otros proyectos.

La base obligatoria es xP3ta/hermes-console. Usa un derivado privado con
upstream conservado, Flutter/Dart, APK propio y firmado. No reescribas la app.
El backend único es mi Hermes actual en el VPS; no crees otro Hermes, escritorio
de prueba ni sandbox. Conecta por Tailscale y HTTPS con auth oficial. Reutiliza
Hermes, Engram oficial y las mejores soluciones de los repositorios de referencia;
no instales scripts externos a ciegas ni inventes APIs. No abras puertos públicos.

Primero F0: inventario read-only de versiones, SO, perfiles, gateway, Tailscale,
Telegram, servicios RTB, memoria y topología de Engram. Revisa commits/licencias,
contratos reales y capacidades de Console. Entrega matriz, ADRs y plan de cambios,
respaldo y rollback. No actualices, reinicies, cambies credenciales, ejecutes
trading ni modifiques producción antes de autorizar el lote concreto.

El objetivo final es una aplicación Android fluida, responsiva, bonita y estable,
con agentes de propósito general sin máximo artificial, perfiles y chats nativos,
comunicación multiagente, equipos grandes mediante orquestación, tareas,
automatizaciones, historial y paridad funcional verificable con Hermes. Cada bot,
incluido Hermes General, conserva su memoria e historial nativos. Engram RTB es
la memoria colectiva, no exclusivamente del General. Implementa el menor RTB
Memory Bridge necesario con publicación selectiva, ACL, procedencia, dedup,
recuperación y outbox. Protege el Engram histórico de mis agentes de desarrollo.
Usa FTS5 de Engram; vectorización solo si se justifica posteriormente.

Implementa por fases y criterios de aceptación, con unidades revisables, tests,
mediciones y documentación. Guarda decisiones técnicas en Engram histórico bajo
el proyecto correcto y en ADRs/Git. Reporta incompatibilidades honestamente y
propón una solución mínima; no des por hecho capacidades de main ni confíes
solo en README. No declare éxito con mocks ni sin evidencias de producción.
Prioriza reutilización, mínimo mantenimiento, privacidad y estabilidad sobre
número de features. La app debe facilitarme la vida, no crear otra plataforma
que yo deba mantener constantemente.
```

# 21. Riesgos, decisiones pendientes y fuentes

## 21.1 Registro de riesgos inicial

| Riesgo | Severidad | Tratamiento / criterio de escalamiento |
|---|---|---|
| Hermes/Console incompatibles con instalación actual | Alta | Inventario y matriz; adaptar cliente o proponer actualización oficial controlada, no forzar. |
| Cambio de protocolo upstream rápido | Alta | Fijar versiones, adaptadores y tests de contratos; mantener parches mínimos. |
| Acceso cruzado a memorias por terminal compartida | Alta | Denegación de tools y permisos reales de SO; deshabilitar capacidades si no existe aislamiento suficiente. |
| Pérdida/corrupción de Engram histórico por versión distinta | Alta | Almacenes separados, servicio histórico verificado y solo lectura, no iniciar nuevos binarios sobre su BD. |
| Duplicación o pérdida de publicaciones | Alta | Claves estables, outbox durable, reconciliación, pruebas de fallos; no prometer exactly-once sin soporte. |
| Extracción LLM omite o confunde información | Media-alta | Historial nativo como evidencia, clasificación/ACL, revisión y recuperación, no confiar en resumen como verdad absoluta. |
| Notificación tardía con app cerrada | Media | Persistencia VPS, buzón al reabrir, background según Android; push opcional explícito. |
| Interrupción de trading o servicios RTB por carga/reinicio | Alta | Cuotas, baseline, cambio autorizado reversible, no pruebas de carga agresivas ni reinicio unilateral. |
| Filtración a proveedor LLM o herramienta externa | Alta | Control de datos y permisos, transparencia de destinos; Tailscale no evita procesamiento externo autorizado. |
| Mantenimiento excesivo por múltiples forks/dependencias | Media-alta | Único derivado Console, Hermes/Engram oficiales, bridge mínimo, P2 solo con valor medible. |
| Licencias/activos incompatibles | Media | Revisar revisión exacta, atribuir, cumplir GPL al distribuir, evitar marcas y claves ajenas. |
| Grupos nativos limitados a seis | Media | Equipos grandes coordinados por tareas oficiales; no ocultar límite ni parchear núcleo sin decisión. |
| Repositorio privado/firmas no disponibles | Media | Confirmar cuenta, permisos y custodia de key; compilar localmente sin publicar hasta autorización. |

## 21.2 Decisiones cerradas frente a datos que Worker debe verificar

**Cerradas:** Console como base; Flutter/Dart; Hermes de producción; Tailscale; aplicación generalista; bots sin límite artificial de registro; memorias nativas por bot e historial Hermes; Engram oficial colectivo separado; Memory Bridge; histórico preservado; grupos grandes mediante equipos/orquestación; APK propio; sin otro Hermes ni sandbox; máxima reutilización y mínimo mantenimiento.

**Pendientes de verificación técnica, no nuevas decisiones de visión:** versión y topología real de Hermes y Engram; SO (Windows/WSL/Linux), perfil principal, puertos/rutas/auth, compatibilidad de Console; proveedor externo activo, plugin Engram existente, mecanismo exacto de acceso histórico, capacidad de persistir trabajos sin socket, detalles de Tailscale y ACL, límites de recursos, dependencias y firma. El documento no inventa SHA/versiones instaladas, destinos privados ni credenciales. Los nombres de interfaces y ejemplos de JSON/pseudocódigo son diseños internos propuestos que Worker debe mapear a contratos reales. Las cifras de rendimiento son metas, no mediciones. No se ha compilado, auditado íntegramente el código, accedido al VPS o conectado un APK en la preparación de esta especificación.

**Decisiones de implementación delegadas con límites:** navegación final, paquetes/librerías existentes de Console que conviene conservar, modalidad MCP/HTTP compatible para Engram, detalles de estado operacional mínimo, modalidad de notificaciones sin relay, cuotas iniciales ajustadas a mediciones. Worker documenta ADR y no cambia una decisión cerrada sin aprobación. No necesita preguntar por cada variable técnica mientras respete objetivos, seguridad y compatibilidad.

## 21.3 Prioridad de fuentes y control de cambios del documento

Este documento recoge las decisiones de las conversaciones del propietario con el investigador, más verificaciones documentales públicas realizadas el 24/11/2026. Las capacidades oficiales documentadas son evidencia de diseño, no prueba en la instalación del propietario. En caso de discrepancia entre documentación de `main`, un cliente comunitario y la versión instalada, prima el contrato comprobado de la versión y las restricciones de seguridad del propietario. Si falta capacidad, registrar bloqueo y ruta compatible. Actualizar este documento mediante versión y ADR cuando el propietario acepte un cambio de alcance. No reemplazarlo por una interpretación resumida de Worker.

## 21.4 Referencias técnicas para Worker

Los enlaces apuntan a repositorios/documentación upstream consultados o identificados como referencias. En F0 sustituir enlaces a `main` por permalinks de SHA/tag para las decisiones y código efectivamente adoptados. El contenido público puede cambiar. Los contratos e ideas descritos aquí son una síntesis y diseño propio, no una reproducción de documentación upstream.

| Ref | Fuente | Aplicación en RTB |
|---|---|---|
| S1 | [Hermes Console](https://github.com/xP3ta/hermes-console) · [Releases](https://github.com/xP3ta/hermes-console/releases) | Base Flutter, capacidades, conexión, licencia y auditoría de cliente. |
| S2 | [Hermes Bot Mode](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/bot-mode.md) · [Desktop](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/desktop.md) | Perfiles, chats canónicos, menciones, grupos, rutinas y loop guard. |
| S3 | [Hermes Agent](https://github.com/NousResearch/hermes-agent) · [Dashboard](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/features/web-dashboard.md) | Backend, administración, versiones y contratos. |
| S4 | [Pomelu](https://github.com/ateymoori/pomelu) · [Plugin Pomelu](https://github.com/ateymoori/pomelu-hermes-plugin) | Flutter UX, notificaciones y patrones de integración. Verificar plugin y flujo de red antes de cualquier adopción. |
| S5 | [Hermes Android](https://github.com/hermes-webui/hermes-android) | Webapp oficial, Android nativo, seguridad y lifecycle; alternativa de referencia, no base. |
| S6 | [Hermes Mobile](https://github.com/muhammad-shameel-ks/hermes-mobile) · [Hermes WebUI](https://github.com/nesquena/hermes-webui) | Patrones de tareas, aprobaciones, grupos, navegación y sesiones. |
| S7 | [Hermes API Server](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/features/api-server.md) · [Kanban](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/features/kanban.md) · [Gateway internals](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/developer-guide/gateway-internals.md) | Admisión, sesiones, ejecución persistente, eventos y coordinación. |
| S8 | [Hermes memory](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/features/memory.md) | Memoria nativa y proveedores externos complementarios. |
| S9 | [Memory provider plugin](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/developer-guide/memory-provider-plugin.md) · [MemoryProvider ABC](https://github.com/NousResearch/hermes-agent/blob/main/agent/memory_provider.py) · [Plugins AGENTS.md](https://github.com/NousResearch/hermes-agent/blob/main/plugins/AGENTS.md) | SDK, lifecycle y contexto de perfil para Bridge. |
| S10 | [MCP de Hermes](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/user-guide/features/mcp.md) · [Configuración MCP](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/reference/mcp-config-reference.md) · [CLI](https://github.com/NousResearch/hermes-agent/blob/main/website/docs/reference/cli-commands.md) | Transportes, descubrimiento, selección de herramientas y diagnóstico. |
| S11 | [Engram](https://github.com/Gentleman-Programming/engram) · [DOCS](https://github.com/Gentleman-Programming/engram/blob/main/DOCS.md) · [Security](https://github.com/Gentleman-Programming/engram/blob/main/SECURITY.md) · [Releases](https://github.com/Gentleman-Programming/engram/releases) | SQLite/FTS5, MCP/API, datos independientes, compatibilidad, operaciones y política de seguridad. |
| S12 | [Gentle AI](https://github.com/Gentleman-Programming/gentle-ai) · [Protocolo Engram](https://github.com/Gentleman-Programming/gentle-ai/blob/main/internal/assets/engram/protocol.md) · [Convenciones](https://github.com/Gentleman-Programming/gentle-ai/blob/main/internal/assets/skills/_shared/engram-convention.md) · [Guía Engram](https://github.com/Gentleman-Programming/gentle-ai/blob/main/docs/engram.md) | Disciplina de memoria, claves, proyectos, resúmenes, recuperación y SDD de Worker. |
| S13 | [Gentle Shell](https://github.com/Gentleman-Programming/gentle-shell) · [Bundled install](https://github.com/Gentleman-Programming/gentle-shell/blob/main/docs/bundled-install.md) · [Referencia](https://github.com/Gentleman-Programming/gentle-shell/blob/main/docs/readme-reference.md) | Entorno Worker, versiones fijadas, seguridad de acceso al Engram compartido y skills. |
| S14 | [Tailscale Serve](https://tailscale.com/docs/features/tailscale-serve) | HTTPS privado dentro del tailnet, reglas de acceso y distinción con Funnel. |
| S15 | [Honcho](https://github.com/plastic-labs/honcho) · [Mem0](https://github.com/mem0ai/mem0) · [Hindsight](https://github.com/vectorize-io/hindsight) | Referencias opcionales; no instalar en versión objetivo. |

---

## Definición final de éxito

El propietario abre RTB Hermes en Android, se conecta de manera privada a su Hermes real, crea y configura los asistentes que necesita, conversa con ellos sin bloqueos, ve resultados y tareas incluso después de cerrar el teléfono, coordina equipos de más de seis sin imponer límites arbitrarios al roster, y consulta desde Hermes General o Telegram lo que concluyeron los especialistas. Cada agente conserva su memoria e historial propios; Engram conserva el conocimiento compartido autorizado y RTB Memory Bridge evita duplicaciones innecesarias, enruta consultas, preserva procedencia y hace visibles los fallos. El Engram histórico de desarrollo permanece protegido, los servicios actuales siguen operativos y el usuario puede mantener la aplicación con Worker y actualizaciones pequeñas, sin depender de rehacerla cada vez que cambia un componente upstream.

**Android es la interfaz. Hermes es el motor. Engram es la memoria colectiva. El VPS realiza el trabajo. El propietario conserva el control.**

**FIN DEL DOCUMENTO MAESTRO · v1.0.0**
