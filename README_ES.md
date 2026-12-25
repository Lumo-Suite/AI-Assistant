<h1 align="center">AI Assistant</h1>

<p align="center"><strong>Agente personal de IA de código abierto para macOS, iOS y Android</strong></p>

<p align="center"><a href="README.md">English</a> · <a href="README_CN.md">简体中文</a> · <a href="README_JA.md">日本語</a> · <strong>Español</strong></p>

<p align="center"><a href="https://fnzero.dev">Sitio web</a> · <a href="https://t.me/open_fnzero">Telegram</a> · <a href="https://discord.gg/jgQagg72ws">Discord</a></p>

<p align="center">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-07785C"></a>
  <a href="desktop/"><img alt="Electron" src="https://img.shields.io/badge/macOS-Electron-243447?logo=electron"></a>
  <a href="mobile/"><img alt="Flutter" src="https://img.shields.io/badge/iOS%20%2B%20Android-Flutter-175EA8?logo=flutter"></a>
  <a href="runtime/"><img alt="DeepSeek DSH" src="https://img.shields.io/badge/runtime-DeepSeek%20DSH-405BC4"></a>
</p>

**Pide a tu Mac que corrija una prueba fallida desde el móvil.** Revisa los cambios antes de guardarlos, autoriza la ejecución en el Mac y consulta el resultado en el teléfono. El mismo asistente puede crear un itinerario a partir de un correo de reserva, detectar posibles cargos duplicados y calcular cuándo podrías quedarte sin saldo.

AI Assistant combina un **agente de escritorio** que prioriza el almacenamiento local y utiliza DeepSeek DSH con una **aplicación Flutter** independiente. Gestiona tus finanzas, correo y viajes desde el móvil. Vincúlalo a un Mac para programar a distancia y colaborar en GitHub.

[Inicio rápido](#start) · [Desarrollo remoto](#coding) · [Finanzas](#finance) · [Automatización](#automation) · [Viajes](#travel) · [Guía móvil](mobile/README.md) · [Incidencias](https://github.com/Lumo-Suite/AI-Assistant/issues)

<a id="coding"></a>

## Programación remota con IA y GitHub Actions

> «Añade una prueba de regresión para el caso en que se importe dos veces la misma transacción bancaria. Muéstrame los cambios antes de modificar los archivos».

1. **Vincula un proyecto.** En «Trabajo remoto» del Mac, elige un repositorio de confianza y escanea el código QR con el móvil. También puedes crear un proyecto Node.js con pruebas de ejemplo.
2. **Revisa el código.** Pon tareas en cola, inspecciona las diferencias y acepta o rechaza los cambios. Autoriza los comandos de prueba y compilación en el Mac y consulta registros y resultados desde el móvil.
3. **Colabora en GitHub.** Con GitHub CLI puedes crear incidencias y ramas remotas, abrir borradores de pull requests desde ramas ya publicadas, enviar comentarios de revisión y seguir las ejecuciones de Actions. Cada escritura en GitHub requiere aprobación en el Mac.

En equipos sin interfaz gráfica, usa el [servidor de proyectos Node.js](desktop/project-server.mjs) en una red local de confianza para editar, probar y compilar. La integración con GitHub funciona desde la aplicación para Mac.

<a id="finance"></a>

## Finanzas personales, OCR de recibos y previsión de saldo

**¿Tendrás saldo para el próximo pago de la tarjeta?** La aplicación móvil calcula cómo cambiará tu saldo en **30 o 90 días** según los pagos de tarjetas y las renovaciones de suscripciones. Consulta el primer día en que podría faltar dinero y los cargos previstos.

| Tarea | Funciones de la aplicación móvil |
| --- | --- |
| Importar extractos | Reconoce capturas de pagos en el dispositivo, importa CSV, Excel (.xlsx) y PDF con texto o recoge facturas por IMAP en segundo plano. |
| Conciliar gastos | Compara posibles duplicados, vincula facturas PDF o XML a pagos registrados y sigue devoluciones y reembolsos. |
| Planificar | Detecta subidas de precio en suscripciones, sigue tus metas de ahorro e inversiones y compara planes de amortización. |
| Sincronizar dispositivos | Intercambia cambios cifrados por la red local. Revisa importes en conflicto y eliminaciones antes de aceptarlos. |

**Prueba sin clave de API.** Importa el [CSV de ejemplo](mobile/examples/账单示例.csv), conserva uno de los dos almuerzos de 28,50 yuanes y confirma el gasto de metro y el ingreso. Las tres operaciones deberían aumentar el saldo en **68,50 yuanes**. [Prueba también con Excel, PDF y facturas](mobile/examples/).

<a id="automation"></a>

## Correo, calendario y automatización de tareas

Consulta reuniones, mensajes importantes, próximos pagos y viajes en el resumen matinal. Las [reglas de automatización](mobile/lib/workflows.dart) del móvil incluyen **12 tipos de activadores**, como confirmaciones de vuelos, caducidad del pasaporte o errores de compilación. Revisa qué tareas creará cada regla antes de activarla.

| Flujo de trabajo | Integraciones y acciones |
| --- | --- |
| Bandeja unificada | Conecta Gmail, Outlook o IMAP. Distingue quién debe responder, prepara borradores y fija plazos de seguimiento. |
| Reuniones | Detecta conflictos en Google Calendar o Microsoft 365, extrae tareas y revisa las actas antes de compartirlas por webhook en Slack o Microsoft Teams. |
| Base de conocimiento personal | Importa páginas compartidas de Notion en el móvil. Busca documentos de Office en el Mac y elige cuáles puede citar el agente. |
| Seguimiento web | Usa palabras clave para seguir fuentes RSS, Atom y páginas estáticas. Lee los párrafos modificados y abre la fuente original. |

<a id="travel"></a>

## Planificación de viajes desde el correo

Extrae datos de vuelos y hoteles de correos de confirmación compatibles. Comprueba los horarios locales, organiza cada día según tu presupuesto y programa avisos antes de que venza la cancelación gratuita. Guarda en el móvil las normas oficiales de entrada y tránsito para consultarlas sin conexión.

![Plan de viaje a Tokio en macOS con zona horaria, presupuesto de alojamiento y lista de preparativos](docs/travel-es.png)

## Agente de escritorio, automatización del navegador y MCP

El [agente de macOS](runtime/assistant.mjs) organiza archivos en la carpeta elegida, rellena formularios en una sesión aislada de Chrome, controla aplicaciones del Mac y ejecuta tareas programadas. Desde los [ajustes de herramientas](src/panels.tsx) puedes importar habilidades locales o conectar servidores **Model Context Protocol (MCP)**. Elige una API compatible con OpenAI Chat Completions. El panel web local permite gestionar modelos, cuentas de correo y sesiones remotas.

**Idiomas de la versión beta.** La aplicación de escritorio y el panel web local se abren en inglés. Puedes elegir español, chino simplificado o japonés en el menú superior derecho. La aplicación Flutter y algunos mensajes del sistema siguen principalmente en chino.

<a id="start"></a>

## Inicio rápido

Clona el repositorio una vez y elige un cliente. Inicia cada bloque de comandos desde la raíz del repositorio.

```sh
git clone https://github.com/Lumo-Suite/AI-Assistant.git
cd AI-Assistant
```

### Cliente Flutter · iOS y Android

Usa Flutter 3.47.1 y Dart 3.13.1. Inicia un emulador Android con Android SDK y JDK 21, o un simulador iOS con Xcode en macOS.

```sh
cd mobile
flutter pub get
flutter devices
flutter run
```

En Finanzas (财务), abre el menú de importación de la esquina superior derecha y elige el [CSV de ejemplo](mobile/examples/账单示例.csv) en el selector de archivos del móvil.

### Agente de escritorio · macOS

Necesitas Node.js 24.2 o posterior, pnpm 10.28.2 y las herramientas de línea de comandos de Xcode con Swift para compilar el componente nativo de macOS.

```sh
pnpm install --frozen-lockfile
pnpm start
```

1. Abre **Ajustes → Servicios de modelos → Añadir modelo**.
2. Introduce la URL base, el identificador del modelo y la clave de API si el proveedor la exige. El ejemplo usa `https://api.deepseek.com` y `deepseek-chat`. La aplicación añade `/chat/completions`.
3. En **Ajustes → Panel web local**, elige **Abrir panel local** para gestionar cuentas de correo, modelos y sesiones remotas. El navegador utiliza una sesión temporal en este Mac.

**Primera tarea del agente.** Prueba con «Enumera los archivos de esta carpeta, agrúpalos por proyecto y propón una estructura sin modificar nada». Elige una carpeta de ejemplo cuando se te solicite. Consulta las [herramientas disponibles](desktop/tools.mjs) y desactiva las que no necesites en «Habilidades».

## Datos y permisos

- Las solicitudes al modelo pueden incluir documentos, fragmentos de correo y archivos del proyecto. Revisa el proveedor y el contenido antes de enviar.
- Mantén en privado la dirección del panel y los códigos de vinculación. Usa una red de confianza. Los scripts de compilación se ejecutan con los permisos de tu cuenta.
- OAuth requiere configuración en cada proveedor. El sistema operativo programa las actualizaciones en segundo plano. Algunas reservas reales, entregas de mensajes y funciones de dispositivos siguen pendientes de [verificación](docs/development-plan.md).

## Desarrollo y pruebas

[Escritorio](desktop/) · [Interfaz React](src/) · [DSH](runtime/) · [Flutter](mobile/lib/) · [Pruebas](tests/). En macOS, instala las dependencias de escritorio y ejecuta estos comandos desde la raíz.

```sh
pnpm test
pnpm build
pnpm test:admin
node tests/check-languages.mjs
cd mobile
flutter pub get
flutter analyze
flutter test
```

Al informar de un error, incluye plataforma, pasos para reproducirlo y resultado esperado. Usa datos ficticios. Evita publicar claves, datos personales o enlaces de vinculación en incidencias o pull requests.

## Licencia

El código se distribuye bajo la [licencia MIT](LICENSE). La fuente Noto Sans SC está sujeta a la [SIL Open Font License](mobile/assets/office/OFL.txt). Las demás dependencias conservan sus licencias.
