<h1 align="center">AI Assistant</h1>

<p align="center"><strong>Asistente personal de IA con almacenamiento local para macOS, iOS y Android</strong></p>

<p align="center"><a href="README.md">English</a> · <a href="README_CN.md">简体中文</a> · <a href="README_JA.md">日本語</a> · <strong>Español</strong></p>

<p align="center"><a href="https://fnzero.dev">Sitio web</a> · <a href="https://t.me/open_fnzero">Telegram</a> · <a href="https://discord.gg/jgQagg72ws">Discord</a></p>

<p align="center">
  <a href="LICENSE"><img alt="MIT" src="https://img.shields.io/badge/license-MIT-07785C"></a>
  <a href="desktop/"><img alt="Electron" src="https://img.shields.io/badge/macOS-Electron-243447?logo=electron"></a>
  <a href="mobile/"><img alt="Flutter" src="https://img.shields.io/badge/iOS%20%2B%20Android-Flutter-175EA8?logo=flutter"></a>
  <a href="runtime/"><img alt="DeepSeek DSH" src="https://img.shields.io/badge/runtime-DeepSeek%20DSH-405BC4"></a>
</p>

Convierte un correo de reserva en un itinerario, revisa un extracto antes de registrar los gastos o envía una tarea de programación desde el móvil a tu Mac. La **aplicación de escritorio con Electron** ejecuta el agente DeepSeek DSH. El **cliente Flutter** permite gestionar tareas y finanzas de forma independiente.

**Versión beta.** La aplicación de escritorio y el panel web local se abren en inglés de forma predeterminada. El menú superior derecho permite elegir español, chino simplificado o japonés. La aplicación Flutter y algunos mensajes del sistema siguen en chino.

[Inicio rápido](#start) · [Guía móvil](mobile/README.md) · [Plan y verificaciones](docs/development-plan.md) · [Issues](https://github.com/Lumo-Suite/AI-Assistant/issues)

![Plan de viaje a Tokio en macOS con zona horaria, presupuesto de alojamiento y lista de preparativos](docs/travel-es.png)

## Casos de uso

| Área | Ejemplo |
| --- | --- |
| Correo y calendario | Conecta Gmail, Outlook o IMAP, revisa los mensajes sin respuesta y detecta reuniones que se solapan en Google Calendar o Microsoft 365. |
| Finanzas | Importa CSV, Excel, extractos PDF con texto e imágenes de recibos. Revisa duplicados, reembolsos y pagos de tarjetas. |
| Viajes | Extrae vuelos y hoteles de las reservas, controla los plazos de cancelación y guarda las normas oficiales de entrada para consultarlas sin conexión. |
| Documentos | Extrae tareas de reuniones, importa páginas compartidas de Notion y busca documentos locales. Revisa las actas antes de enviarlas por webhook a Slack o Teams. |
| Desarrollo remoto | Vincula el móvil a un proyecto de confianza, revisa los cambios y autoriza compilaciones. Consulta incidencias, pull requests y ejecuciones de GitHub Actions. |
| Sincronización | Intercambia cambios cifrados del registro contable por la red local. Revisa importes en conflicto y eliminaciones antes de confirmar. |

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

**Prueba sin clave de API.** Abre el [CSV de ejemplo](mobile/examples/账单示例.csv) desde el menú de importación de Finanzas (财务). Conserva solo uno de los dos almuerzos de 28,50 yuanes. Comprueba el gasto de 3 yuanes en metro y el ingreso de 100 yuanes. Confirma solo las filas que quieras guardar. También hay [ejemplos de extractos PDF y facturas](mobile/examples/).

### Agente de escritorio · macOS

Necesitas Node.js 24.2 o posterior, pnpm 10.28.2 y las herramientas de línea de comandos de Xcode con Swift para compilar el componente nativo de macOS.

```sh
pnpm install --frozen-lockfile
pnpm start
```

1. Abre Ajustes (设置) → Servicios de modelos (模型服务) → Añadir modelo (添加模型).
2. Introduce la URL base, el identificador del modelo y la clave de API si el proveedor la exige. El ejemplo usa `https://api.deepseek.com` y `deepseek-chat`. La aplicación añade `/chat/completions`.
3. Configura el correo y los proyectos en 本机网页管理 → 打开本机管理页. La consola del navegador usa una sesión temporal en este Mac.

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
cd mobile
flutter pub get
flutter analyze
flutter test
```

Al informar de un error, incluye plataforma, pasos para reproducirlo y resultado esperado. Usa datos ficticios. Evita publicar claves, datos personales o enlaces de vinculación en incidencias o pull requests.

## Licencia

El código se distribuye bajo la [licencia MIT](LICENSE). La fuente Noto Sans SC está sujeta a la [SIL Open Font License](mobile/assets/office/OFL.txt). Las demás dependencias conservan sus licencias.
