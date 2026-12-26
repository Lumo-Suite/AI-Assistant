<h1 align="center">AI Assistant</h1>

<p align="center"><strong>Agente personal de IA de código abierto para macOS, Windows, iOS y Android</strong></p>

<p align="center"><a href="README.md">English</a> · <a href="README_CN.md">简体中文</a> · <a href="README_JA.md">日本語</a> · <strong>Español</strong></p>

<p align="center"><a href="https://fnzero.dev">Sitio web</a> · <a href="https://t.me/open_fnzero">Telegram</a> · <a href="https://discord.gg/jgQagg72ws">Discord</a></p>

<p align="center">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-07785C"></a>
  <a href="desktop/"><img alt="Electron" src="https://img.shields.io/badge/macOS%20%2B%20Windows-Electron-243447?logo=electron"></a>
  <a href="mobile/"><img alt="Flutter" src="https://img.shields.io/badge/iOS%20%2B%20Android-Flutter-175EA8?logo=flutter"></a>
  <a href="runtime/"><img alt="DeepSeek DSH" src="https://img.shields.io/badge/runtime-DeepSeek%20DSH-405BC4"></a>
</p>

**Empieza el día con un resumen, convierte actas en tareas, revisa código desde el móvil y concilia gastos al volver de viaje.** AI Assistant conecta tu correo, calendario, documentos, finanzas personales y herramientas de desarrollo.

Gestiona tareas, correo, finanzas y asuntos familiares desde el móvil. Vincúlalo a un escritorio con **DeepSeek DSH** para delegar tareas de programación, revisar cambios y consultar los resultados de las pruebas.

[Inicio rápido](#start) · [Catálogo de funciones](#features) · [Guía móvil](mobile/README.md) · [Incidencias](https://github.com/Lumo-Suite/AI-Assistant/issues)

<a id="features"></a>

## 88 funciones en 11 áreas

| Qué quiero hacer | Ver funciones |
| --- | --- |
| Leer adjuntos, ordenar archivos y rellenar formularios | [Agente de IA y control del equipo](#agent) |
| Organizar el día, detectar conflictos y anticipar vencimientos | [Planificación y automatización](#automation) |
| Pasar del correo a la reunión y dar seguimiento | [Correo, calendarios y reuniones](#mail) |
| Pasar capturas, extractos y facturas al registro de gastos | [Gastos y conciliación](#finance) |
| Entender el gasto y prever cuándo faltará saldo | [Presupuesto, patrimonio y liquidez](#money) |
| Comparar precios, preparar viajes internacionales y controlar gastos | [Viajes y reservas](#travel) |
| Buscar fuentes y seguir cambios y plazos | [Memoria, documentos y monitorización](#knowledge) |
| Seguir pedidos, garantías, tareas familiares y contactos | [Compras, hogar y carrera](#life) |
| Programar cuidados y comparar revisiones | [Salud y cuidados familiares](#health) |
| Coordinar cambios, pruebas, compilaciones y publicación desde el móvil | [Programación remota con IA y GitHub](#coding) |
| Gestionar modelos, correo, dispositivos y recuperación | [Administración web, sincronización y privacidad](#control) |

**Móvil** indica la aplicación Flutter para iOS y Android. **Escritorio** indica la aplicación Electron para macOS y Windows. **Escritorio vinculado** requiere una red de confianza y autorización en el equipo anfitrión. Las funciones varían según el cliente. Los servicios externos pueden requerir cuenta, permisos o credenciales.

<a id="agent"></a>

### Agente de IA y control del equipo

| Función | Qué puede hacer el asistente | Dónde |
| --- | --- | --- |
| **Chat** | Lee respuestas en tiempo real, cambia de modelo, retoma conversaciones o detén la generación. | macOS, Windows |
| **Archivos e imágenes** | Arrastra adjuntos o pega capturas para analizarlas con un modelo de visión. | macOS, Windows |
| **Voz y atajos** | Usa ⌘⇧Space para escribir y ⌘⇧M para dictar. Elige voz y velocidad de lectura. | macOS, Windows |
| **Archivos** | Enumera, lee, crea, mueve, edita y elimina archivos en la carpeta elegida. | macOS, Windows |
| **Navegador** | Abre páginas, lee contenido, pulsa elementos y rellena formularios en una sesión aislada de Chrome. | macOS, Windows |
| **Aplicaciones de escritorio** | Consulta ventanas, escribe, haz clic y captura la pantalla con permiso del sistema. | macOS, Windows |
| **Habilidades y MCP** | Importa habilidades locales, conecta servidores MCP mediante Streamable HTTP y activa cada herramienta por separado. | macOS, Windows |
| **Chat desde el móvil** | Vincula solo el chat sin dar acceso al proyecto. Guarda la respuesta o divídela en tareas. | macOS / Windows vinculado |

[Agente de IA](runtime/assistant.mjs) · [MCP](desktop/tools.mjs)

<a id="automation"></a>

### Planificación y automatización

| Función | Qué puede hacer el asistente | Dónde |
| --- | --- | --- |
| **Tareas y avisos** | Añade tareas con fecha en lenguaje natural, revisa la semana y aplaza o completa pendientes. | macOS, Windows y móvil |
| **Listas en bloque** | Pega texto o Markdown, comprueba fechas, omite duplicados, importa una selección y deshaz cambios. | Móvil |
| **Tareas de IA programadas** | Ejecuta instrucciones una vez, a diario o cada semana. Consulta el historial, pausa o reintenta. | macOS, Windows |
| **Resumen diario** | Revisa agenda y correo. En el móvil añade pagos, presupuestos, viajes y avance de proyectos. | macOS, Windows y móvil |
| **Centro de avisos** | Revisa por origen, aplaza una hora, oculta por hoy o prepara una petición para el Mac. | Móvil |
| **Tiempo y trayecto** | Consulta Open-Meteo, calcula la salida con margen y abre mapas. Hay tiempos de tráfico para algunas rutas de Hong Kong. | Móvil |
| **Reglas** | Describe la regla en chino o elige una plantilla. Previsualiza, evita duplicados, añade tareas locales y revisa, reintenta o deshaz ejecuciones. | Móvil |
| **12 activadores** | Gastos grandes, informes mensuales, facturas, correos de vuelos y hoteles, tarjetas, renovaciones, invitaciones, actas, entregas, compilaciones fallidas y caducidad del pasaporte. | Móvil |

La creación automática de tareas está desactivada inicialmente. Al activarla se comprueba al abrir la aplicación y con la pantalla de inicio en primer plano. Se omite si el registro financiero está cifrado. [Reglas de automatización](mobile/lib/workflows.dart)

<a id="mail"></a>

### Correo, calendarios y reuniones

| Función | Qué puede hacer el asistente | Dónde |
| --- | --- | --- |
| **Varias cuentas** | Conecta Gmail, Outlook, Microsoft 365 e IMAP personalizado. En Mac también puedes consultar Apple Mail. | macOS, Windows y móvil |
| **Bandeja unificada** | Busca entre cuentas, filtra mensajes sin leer o destacados y controla respuestas pendientes. | macOS, Windows y móvil |
| **Respuestas y resúmenes** | En el escritorio, extrae tareas y plazos y redacta con IA. En el móvil, edita plantillas locales y envía desde tu aplicación de correo. | macOS, Windows y móvil |
| **Seguimiento** | Vincula un aviso al mensaje original, comprueba a quién le toca responder y cierra el seguimiento. | macOS, Windows |
| **Correo en segundo plano** | Recoge nuevas facturas, actualiza resúmenes y reservas y reintenta las cuentas que fallen. | Móvil |
| **Conflictos de calendario** | Consulta calendarios del sistema. En el móvil detecta solapamientos con acceso de lectura a Google Calendar y Microsoft 365. | macOS, Windows y móvil |
| **Actas** | Extrae decisiones, responsables y plazos de notas o transcripciones autorizadas. Revisa las tareas antes de añadirlas. | macOS, Windows y móvil |
| **Informes y difusión** | Genera y revisa informes. Comparte por el sistema o mediante webhooks de Slack, Teams, Feishu, DingTalk y WeCom. | Móvil |

[↑ Volver al catálogo](#features) · [Inicio rápido](#start)

<a id="finance"></a>

### Gastos y conciliación

| Función | Qué puede hacer el asistente | Dónde |
| --- | --- | --- |
| **Registro rápido** | Escribe en chino, por ejemplo «午餐 28 元», y revisa categoría, fecha y cuenta. | Móvil |
| **OCR de pagos** | Reconoce una o varias operaciones por captura en el dispositivo o pega texto del extracto. | Móvil |
| **Extractos bancarios** | Importa CSV o TSV en UTF-8, Excel (XLSX) y PDF con texto. Filtra, suma, confirma por lotes y deshaz. | Móvil |
| **Facturas por correo** | Extrae operaciones de mensajes y adjuntos IMAP o selecciona correos con acceso de lectura a Gmail. Confirma antes de registrar. | Móvil |
| **Duplicados** | Compara referencias, fechas, importes y comercios. Vincula registros a pagos existentes. | Móvil |
| **Facturas electrónicas** | Extrae números y totales de PDF o XML, concilia entre meses y evita reutilizar facturas. | Móvil |
| **Reembolsos** | Registra aprobaciones, cobros y deducciones por proyecto y exporta un CSV anual. | Móvil |
| **Devoluciones** | Anota devoluciones parciales, confirma el cobro y ajusta el gasto del mes original. Puedes deshacerlo. | Móvil |

**Prueba sin clave de API.** Importa el [CSV de ejemplo](mobile/examples/账单示例.csv), conserva uno de los dos almuerzos de 28,50 yuanes y confirma el gasto de metro y el ingreso. Las tres operaciones deberían aumentar el saldo en **68,50 yuanes**. [Prueba también con Excel, PDF y facturas](mobile/examples/).

<a id="money"></a>

### Presupuesto, patrimonio y liquidez

| Función | Qué puede hacer el asistente | Dónde |
| --- | --- | --- |
| **Análisis de gastos** | Revisa seis meses de tendencias, presupuesto restante, límite diario, importes atípicos y posibles cargos duplicados. | Móvil |
| **Patrimonio neto** | Registra efectivo, bancos, monederos, deudas y saldos pendientes de tarjetas. | Móvil |
| **Transferencias** | Anota movimientos y comisiones, revisa saldos mensuales y deshaz registros de pagos. | Móvil |
| **Tarjetas** | Controla periodos, vencimientos y saldos pendientes. Registra pagos parciales. | Móvil |
| **Suscripciones** | Controla cuotas mensuales, trimestrales y anuales, subidas e inactividad según el uso anotado. Exporta vencimientos a ICS. | Móvil |
| **Previsión a 30 o 90 días** | Compara activos con pagos de tarjetas y suscripciones para hallar el primer déficit. Excluye futuros ingresos y gastos diarios. | Móvil |
| **Divisas y metas** | Sigue tus ahorros y lleva un registro separado en CNY, USD, HKD, JPY, EUR y GBP con tipos manuales. | Móvil |
| **Inversiones y préstamos** | Calcula resultados con posiciones, costes y precios manuales. Simula amortizaciones anticipadas a tipo fijo. | Móvil |
| **Presupuesto familiar** | Reparte gastos, recalcula devoluciones y comparte archivos cifrados con permisos de lectura, registro o gestión. | Móvil |

<a id="travel"></a>

### Viajes y reservas

| Función | Qué puede hacer el asistente | Dónde |
| --- | --- | --- |
| **Trenes y vuelos** | Busca en 12306 o Ctrip, revisa confirmaciones, avisos y conflictos. Compra con el proveedor. | macOS, Windows |
| **Correos de reserva** | Extrae datos estructurados de vuelos, trenes y hoteles de la bandeja o EML. Autoriza por remitente la incorporación automática. | Móvil |
| **Itinerarios** | Gestiona vuelos, trenes, hoteles, traslados y alquileres con sus horarios, cambios y cancelaciones. Exporta ICS. Los cambios locales no modifican la reserva externa. | Móvil |
| **Rutas y hoteles** | Planifica actividades, suma costes, busca en Booking.com y fija avisos de cancelación gratuita. | macOS, Windows |
| **Reservas de hotel** | Con credenciales de Amadeus, busca y reconfirma tarifas que admitan reserva temporal antes de enviar la solicitud. | Móvil |
| **Traslados** | Consulta, reserva o solicita cancelar traslados privados directos entre aeropuertos para una persona con Amadeus. | Móvil |
| **Alquiler de coches** | Filtra Getaround en seis ciudades europeas por tipo, plazas y presupuesto. Sigue cambios y registra reservas externas. | Móvil |
| **Vuelos y precios** | Vigila el panel del aeropuerto de Hong Kong y fija precios objetivo en euros para rutas compatibles de Ryanair. | Móvil |
| **Preparativos** | Guarda listas, previsiones, notas y extractos bilingües de guías oficiales de entrada y tránsito sin conexión. | Móvil |
| **Traducción en 8 idiomas** | Traduce texto, voz transcrita e imágenes con paquetes en dispositivos compatibles. Compara menús línea por línea. | Móvil |
| **Presupuesto de viaje** | Compara transporte y noches de hotel según el grupo. Sigue gastos en varias divisas y reembolsos pendientes. | Móvil |

Amadeus usa el entorno de pruebas de forma predeterminada. Las reservas reales pueden generar cargos. Comprueba precios, datos de viajeros y condiciones de cancelación.

![Plan de viaje a Tokio en macOS con zona horaria, presupuesto de alojamiento y lista de preparativos](docs/travel-es.png)

[↑ Volver al catálogo](#features) · [Inicio rápido](#start)

<a id="knowledge"></a>

### Memoria, documentos y monitorización

| Función | Qué puede hacer el asistente | Dónde |
| --- | --- | --- |
| **Memoria a largo plazo** | Guarda, busca, edita y elimina preferencias, hechos y proyectos. Revisa contradicciones en el escritorio. | macOS, Windows y móvil |
| **Búsqueda documental** | Importa Word, Excel, PowerPoint, PDF con texto y texto plano. Controla las citas y localiza fragmentos en el escritorio. | macOS, Windows y móvil |
| **Web y Notion** | Guarda copias locales de páginas HTTPS y páginas compartidas de Notion. | Móvil |
| **Exportación** | Exporta el texto de un registro a DOCX, XLSX, PPTX o PDF. | Móvil |
| **Seguimiento de fuentes** | Sigue RSS, Atom y páginas estáticas por palabras clave. Consulta cambios, fechas y enlaces originales. | Móvil |
| **Documentos privados** | Cifra identificaciones, pólizas y contratos. Recibe avisos de vencimiento sin hacer consultable el contenido. | Móvil |

<a id="life"></a>

### Compras, hogar y carrera

| Función | Qué puede hacer el asistente | Dónde |
| --- | --- | --- |
| **Comparación de precios** | Agrupa productos equivalentes y sigue cambios en páginas públicas con ofertas estructuradas. | Móvil |
| **Pedidos y paquetes** | Registra números de seguimiento y estados recibidos por correo. Guarda justificantes y fechas de entrega. | Móvil |
| **Devoluciones y garantías** | Calcula plazos según compra, entrega y condiciones de la tienda. Programa avisos. | Móvil |
| **Vivienda y vehículo** | Registra alquiler, suministros, internet, seguros, inspecciones, mantenimiento, aparcamiento y recarga. Comprueba recibos. | Móvil |
| **Familia y mascotas** | Asigna tareas y cuidados con etiquetas locales por miembro. Recuerda cumpleaños y aniversarios. | Móvil |
| **Proyectos** | Divide planes en tareas, genera informes de avance y detecta retrasos o plazos concentrados. | Móvil |
| **Clientes** | Registra por oportunidad la etapa, la última conversación y el próximo paso. | Móvil |
| **Empleo** | Importa ofertas públicas de Greenhouse y compara palabras clave con tu CV en local. Identifica lagunas y programa contactos. | Móvil |

[↑ Volver al catálogo](#features) · [Inicio rápido](#start)

<a id="health"></a>

### Salud y cuidados familiares

| Función | Qué puede hacer el asistente | Dónde |
| --- | --- | --- |
| **Tendencias** | Consulta siete días de pasos, sueño y peso con acceso de lectura a Apple Salud o Health Connect. | Móvil |
| **Actividad y nutrición** | Distribuye ejercicio semanal, registra comidas y programa avisos para beber agua, descansar y dormir. | Móvil |
| **Medicación y citas** | Programa avisos periódicos por persona y a distintas horas. Registra la hora real incluso después. | Móvil |
| **Analíticas** | Extrae valores e intervalos de imágenes, PDF con texto o TXT. Comprueba el original y compara resultados en las mismas unidades. | Móvil |
| **Historial familiar** | Consulta visitas y costes anuales, configura contraseñas por persona y comparte resúmenes cifrados con consentimiento. | Móvil |

Los registros de salud son para seguimiento personal. Contrasta los valores con el informe original y consulta a un profesional sanitario.

<a id="coding"></a>

### Programación remota con IA y GitHub

> «Añade una prueba de regresión para el caso en que se importe dos veces la misma transacción bancaria. Muéstrame los cambios antes de modificar los archivos».

| Función | Qué puede hacer el asistente | Dónde |
| --- | --- | --- |
| **Vinculación** | Escanea el QR en una red de confianza y cambia de equipo, proyecto o borrador. También puedes conectar al escritorio desde el navegador móvil. | escritorio vinculado |
| **Nuevo proyecto** | Crea un ejemplo Node.js con pruebas, scripts de compilación y repositorio Git local. | macOS, Windows |
| **Cambios de código** | Solicita cambios en el proyecto elegido, revisa diferencias línea a línea y acepta o rechaza escrituras. | escritorio vinculado |
| **Cola** | Añade hasta 10 tareas en espera por proyecto, consulta registros, cancela pendientes y reintenta fallos. | escritorio vinculado |
| **Pruebas y compilación** | Con aprobación del equipo, ejecuta pruebas y comprueba artefactos y hashes de Node.js, APK Android, iOS sin firmar y macOS. | escritorio vinculado |
| **Recuperación** | Revisa y revierte hasta 20 escrituras recientes durante la sesión. Tras reiniciar, vuelve a vincular para revisar, reintentar o descartar tareas. | macOS, Windows |
| **Tablas web a CSV** | Elige una página estática pública y el número de tabla, revisa el resultado y autoriza guardar el CSV. | escritorio vinculado |
| **Colaboración en GitHub** | Crea incidencias, ramas remotas, borradores de PR y comentarios con GitHub CLI sobre cambios publicados. Autoriza cada escritura en el equipo anfitrión. | escritorio vinculado |
| **GitHub Actions** | Consulta las últimas 20 ejecuciones y sigue hasta 8 a la vez con avisos de finalización en Mac si están permitidos. | escritorio vinculado |
| **GitHub Pages** | Configura el flujo y comprueba URL, visibilidad, rama y commit. Autoriza la publicación y sigue la ejecución. | escritorio vinculado |
| **Servidor sin interfaz** | Vincula un servidor Node.js en la red local. Autoriza la vinculación, pruebas y compilaciones desde el terminal. | Servidor |

[Servidor de proyectos](desktop/project-server.mjs) · [Flujo de publicación](desktop/assistant-pages.yml)

<a id="control"></a>

### Administración web, sincronización y privacidad

| Función | Qué puede hacer el asistente | Dónde |
| --- | --- | --- |
| **Modelos** | Conecta DeepSeek o una API compatible con OpenAI Chat Completions, prueba la conexión, configura visión y cambia de modelo predeterminado. | macOS, Windows y web |
| **Panel local** | Añade cuentas, renueva permisos, elimina conexiones, consulta tareas, cancela pendientes y detén el acceso remoto en una sesión temporal. | macOS, Windows y web |
| **Protección del registro** | Establece una contraseña independiente, exporta copias cifradas y revisa conflictos antes de combinar o restaurar. | Móvil |
| **Sincronización** | Verifica huellas y sincroniza en ambos sentidos por LAN o mediante archivos cifrados. Revisa conflictos, eliminaciones y registros vinculados. | Móvil |
| **Registro financiero en segundo plano** | Combina operaciones independientes con un equipo en espera en la red cuando el sistema lo permita. Los registros con contraseña requieren sincronización manual. | Móvil |
| **Historial** | Conserva las 7 últimas versiones de la agenda y del registro financiero. Previsualiza antes de restaurar y consulta el historial de recuperación. | Móvil |

**Idiomas de la versión beta.** La aplicación de escritorio y el panel web local se abren en inglés. Puedes elegir español, chino simplificado o japonés en el menú superior derecho. La aplicación Flutter y algunos mensajes del sistema siguen principalmente en chino.

[↑ Volver al catálogo](#features) · [Inicio rápido](#start)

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

### Agente de escritorio · macOS y Windows

Necesitas Node.js 24.2 o posterior y pnpm 10.28.2. macOS compila el componente Swift con Xcode Command Line Tools. Windows usa el adaptador nativo de PowerShell para voz, dictado, capturas, ventanas y calendario de Outlook.

```sh
pnpm install --frozen-lockfile
pnpm start
```

Genera artefactos para cada plataforma:

```sh
pnpm run package              # DMG de macOS
pnpm run package:win          # instalador NSIS x64 de Windows
pnpm run package:win:portable # EXE portátil x64 de Windows
```

1. Abre **Ajustes → Servicios de modelos → Añadir modelo**.
2. Introduce la URL base, el identificador del modelo y la clave de API si el proveedor la exige. El ejemplo usa `https://api.deepseek.com` y `deepseek-chat`. La aplicación añade `/chat/completions`.
3. En **Ajustes → Panel web local**, elige **Abrir panel local** para gestionar cuentas de correo, modelos y sesiones remotas. El navegador utiliza una sesión temporal en este equipo de escritorio.

**Primera tarea del agente.** Prueba con «Enumera los archivos de esta carpeta, agrúpalos por proyecto y propón una estructura sin modificar nada». Elige una carpeta de ejemplo cuando se te solicite. Consulta las [herramientas disponibles](desktop/tools.mjs) y desactiva las que no necesites en «Habilidades».

## Compatibilidad con Windows

El cliente de escritorio para Windows es una aplicación Electron con soporte oficial. Incluye sesiones DSH/modelos locales, análisis de archivos e imágenes, voz y dictado con PowerShell, capturas, ventanas, teclado y ratón, bandeja del sistema, inicio automático, atajos globales, notificaciones, calendario de Outlook, conexión desde Flutter, programación con IA, pruebas, compilaciones y flujos de GitHub. Genera instaladores NSIS y EXE portátiles y comprueba actualizaciones en GitHub Releases.

La automatización de Apple Mail y Apple Calendar es exclusiva de macOS. El calendario de Outlook requiere un perfil de Outlook de escritorio. Flutter Windows usa SQLite local y notificaciones de Windows. Las integraciones de salud y la programación de correo en segundo plano dependen del sistema operativo.

## Datos y permisos

- Las solicitudes al modelo pueden incluir documentos, fragmentos de correo y archivos del proyecto. Revisa el proveedor y el contenido antes de enviar.
- Mantén en privado la dirección del panel y los códigos de vinculación. Usa una red de confianza. Los scripts de compilación se ejecutan con los permisos de tu cuenta.
- OAuth requiere configuración en cada proveedor. El sistema operativo programa las actualizaciones en segundo plano. Algunas reservas reales, entregas de mensajes y funciones de dispositivos siguen pendientes de [verificación](docs/development-plan.md).

## Desarrollo y pruebas

[Escritorio](desktop/) · [Interfaz React](src/) · [DSH](runtime/) · [Flutter](mobile/lib/) · [Pruebas](tests/). Instala las dependencias de escritorio y ejecuta estos comandos desde la raíz. Compila Windows en Windows o mediante GitHub Actions.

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
