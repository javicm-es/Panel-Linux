# Panel Linux

Aplicación de macOS en SwiftUI para administrar dos equipos Linux por SSH. Muestra su disponibilidad y permite actualizar paquetes, consultar nuevas versiones de la distribución y reiniciar cada equipo por separado. También permite apagar LP760. Controla la máquina virtual win11-eng mediante virsh en LP760.

## Compilación local

Se necesitan las herramientas de línea de comandos de Xcode. Desde la raíz del proyecto en la terminal de VS Code, ejecuta

```sh
sh build.sh
open "Panel Linux.app"
```

El script usa swiftc, crea el paquete de macOS y aplica una firma local. El icono está en Pollito.icns. El código de la interfaz y las operaciones remotas está en Panel.swift.

## Configuración

- LP460 usa el alias SSH lp460-ts y Fedora con DNF5.
- LP760 usa el alias SSH lp760-ts y Ubuntu con APT. La máquina virtual se gestiona en qemu:///system.
- Configura los alias y claves fuera del proyecto en ~/.ssh/config. Comprueba las huellas de los servidores antes de usar la app. La autenticación por clave debe funcionar sin interacción.
- Para adaptar el panel a otros equipos, revisa Dashboard, Machine.host, guardOS, vmQuery y las referencias a win11-eng en Panel.swift.
- La contraseña de sudo se introduce en la interfaz. La opción de guardarla utiliza el Llavero de macOS. El cambio de versión abre una sesión interactiva en Terminal con tmux.

## Uso

La consulta SSH se repite cada 30 segundos. Un fallo de conexión no demuestra que el equipo esté apagado. Antes de reiniciar un servidor revisa las máquinas virtuales activas. Haz una copia de seguridad antes de cambiar de distribución.
