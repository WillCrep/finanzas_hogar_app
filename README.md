# Finanzas Hogar

Aplicación Flutter de finanzas personales y del hogar con funcionamiento
offline-first. Las cuentas, movimientos, categorías, bienes, pagos fijos y metas
se guardan en SQLite en el dispositivo y permanecen disponibles sin iniciar
sesión ni tener conexión.

Al entrar, elige **Continuar sin iniciar sesión** para usar la aplicación de
forma local. El inicio de sesión es opcional y se utiliza únicamente para
obtener el token necesario para las funciones de IA. La aplicación no descarga
ni sincroniza datos financieros con la nube.
Las categorías de ingresos, gastos y bienes, los tipos de cuenta y los medios
de transacción se administran desde **Configuración > Categorías y tipos**.
Las cuentas pueden aceptar una sola moneda o movimientos en varias monedas.
Las transferencias entre cuentas propias son movimientos internos: aparecen en
el historial y actualizan los saldos, pero no se cuentan como ingreso ni gasto.
Las transferencias ya registradas con su identificador quedan excluidas de los
totales y gráficos automáticamente; los pagos de tarjeta mantienen su efecto
en el saldo adeudado.
Los movimientos conservan el importe original y guardan su equivalente en la
moneda de la cuenta. Para USD/PEN se consulta primero la serie del BCRP; si no
está publicada la cotización de hoy, se usa
[ExchangeRate-API](https://www.exchangerate-api.com). Para fechas anteriores se
recurre a SUNAT y, si hace falta, a la cotización publicada más
reciente de los siete días previos; nunca se aplica la tasa actual a un gasto
histórico. Si no hay datos en línea, se puede ingresar el cambio manualmente.
La fuente y la fecha efectiva quedan registradas y se muestran en el detalle
del movimiento. Las suscripciones, cuotas y abonos de tarjeta también guardan
el tipo de cambio aplicado.
Las compras en cuotas estiman una cuota fija usando la TEA configurada en la
tarjeta; la cuota estimada se puede ajustar al registrar cada compra. Para
promociones sin intereses, configura TEA 0%.
El nombre del perfil local y del hogar se editan desde el icono de personas en
la barra superior. Allí también puedes administrar miembros; sus gastos
compartidos se atribuyen al miembro seleccionado y se calcula una división
equitativa local.
El escaneo de boletas con IA requiere conexión. El asistente financiero se abre
desde el botón ✨ de la barra superior y también requiere sesión y conexión. La
primera vez solicita consentimiento: la pregunta y un contexto limitado de
movimientos recientes, saldos, bienes, pagos fijos, metas y deudas se envían a
Groq a través de la API autenticada. No se envían contraseñas, tokens,
ubicaciones ni descripciones de movimientos; el historial no se persiste en la
app. Consulta las políticas de Groq para conocer su tratamiento de solicitudes.
El permiso se puede revocar desde el asistente. Los gráficos sugeridos por la
IA se calculan en el dispositivo usando los movimientos locales: líneas y
barras para tendencias y comparaciones, gráficos circulares para distribuciones
por categoría/comercio y tablas con totales. No se generan proyecciones.

Para ejecutar el proyecto:

```shell
flutter pub get
flutter run
```
