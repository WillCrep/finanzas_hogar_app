# Finanzas Hogar

Aplicación Flutter de finanzas personales y del hogar con funcionamiento
offline-first. Las cuentas, movimientos, categorías, bienes, pagos fijos y metas
se guardan en SQLite en el dispositivo y permanecen disponibles sin iniciar
sesión ni tener conexión.

Al entrar, elige **Continuar sin iniciar sesión** para usar la aplicación de
forma local. El inicio de sesión es opcional y se utiliza únicamente para
obtener el token necesario para el análisis de boletas con IA. La aplicación no
descarga ni sincroniza datos financieros con la nube.
Las categorías de ingresos, gastos y bienes, así como los tipos de cuenta, se
pueden agregar o quitar desde la pestaña **Categorías**.
El nombre del perfil local y del hogar se editan desde el icono de personas en
la barra superior. Allí también puedes administrar miembros; sus gastos
compartidos se atribuyen al miembro seleccionado y se calcula una división
equitativa local.
El escaneo de boletas con IA requiere conexión.

Para ejecutar el proyecto:

```shell
flutter pub get
flutter run
```
