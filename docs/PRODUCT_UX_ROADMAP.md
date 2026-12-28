# Infinibay — Estrategia de Producto, Auditoría UX y Roadmap Priorizado

> **Propósito de este documento:** Servir como brújula práctica de producto y experiencia de usuario (UX) para evolucionar **Infinibay** (Next.js + Harbor UI + GraphQL/Prisma + **Infinibay Core** QEMU/KVM + **Infinibay Client** *powered by InfiniGPU* en Rust + **Infinibay Agent** `infinibay-agent`) desde una plataforma potente de ingeniería hacia un producto autoexplicativo, consistente y listo para adopción masiva — ítem por ítem.

---

## Resumen Ejecutivo

Infinibay ya cuenta con una base técnica diferenciadora y difícil de replicar:
- **Orquestación completa:** Next.js + Harbor UI + GraphQL/Prisma + QEMU/KVM multi-nodo.
- **Experiencia remota nativa de baja latencia:** **Infinibay Client** (*powered by InfiniGPU*, binario `infinigpu-client`) con aceleración GPU, redirección USB 3.0 (`--usb`), audio/micrófono bidireccional (`--mic`), portapapeles, subida de archivos (`--upload`) y carpeta compartida en vivo (`--share-dir` / 9p).
- **Gestión inteligente dentro del SO:** **Infinibay Agent** (`infinibay-agent`) para métricas, servicios, scripts, firewall, backups, recomendaciones y automatizaciones.

**El principal cuello de botella actual no es capacidad técnica, sino fricción UX y consistencia operativa:**
1. Varias capacidades ya existen en backend o CLI, pero el usuario no técnico no las descubre o no puede accionarlas con 1 clic.
2. Existen inconsistencias visibles entre vistas (Global vs. Departamento vs. Detalle de VM) en headers, badges de estado, ayudas contextuales y menús de acciones.
3. Faltan "redes de seguridad" cotidianas (botón de auto-reparación, checkpoints rápidos tipo *Undo*, historial persistente en BD y paquete de conexión 1-clic para usuarios finales).

---

## 1. Perfiles de Cliente Objetivo (Target Personas)

Cada decisión de UI, copy, default y feature del roadmap debe validarse contra estas 4 personas reales:

### Persona 1: PyME / Estudio / Agencia sin Sysadmin
- **Perfil:** Dueño o director operativo de un estudio de arquitectura, contabilidad, marketing o soporte (5–20 empleados). Usa Windows y Linux para oficina/diseño.
- **Contexto:** Cero tiempo para aprender virtualización, cero interés en abrir una terminal o leer logs de `libvirt`.
- **Dolores principales:**
  - Miedo a romper algo y perder el trabajo del equipo.
  - No sabe si sus desktops están respaldados o protegidos con firewall.
  - Cuando un escritorio "no conecta" o "va lento", no sabe si es la red, el agente **Infinibay Agent** o el disco lleno.
- **Qué necesita de Infinibay:**
  - Backups automáticos en 1 clic con verificación visual ("Último backup exitoso hace 4h").
  - Perfiles de firewall preconfigurados ("Oficina estándar", "Solo intranet", "Aislado").
  - Unidad compartida del departamento lista sin configurar Samba/9p manualmente.
  - Botón **"Diagnosticar y reparar"** (*Fix It*) que resuelva el 80% de fallos comunes sin CLI.
- **Criterio de éxito:** Un empleado nuevo tiene su escritorio seguro, con carpeta compartida y backup diario, sin que el dueño toque una sola línea de comando.

### Persona 2: Creador / Gamer / Workstation Remota con GPU
- **Perfil:** Editor de video, artista 3D, streamer o gamer que corre apps pesadas o juegos en su servidor con GPU usando **Infinibay Client** (*powered by InfiniGPU*).
- **Contexto:** Quiere latencia mínima, 60+ fps estables, periféricos físicos (gamepads Xbox/PlayStation, headsets USB, micrófonos, tabletas Wacom) y mover archivos entre su laptop y la VM sin fricción.
- **Dolores principales:**
  - Hoy debe pasar flags por CLI (`--usb 045e:02ea --mic --share-dir ~/Descargas --upload ...`) o recordar atajos ocultos (`Ctrl+Shift+M`).
  - Ajustar Windows/Linux para baja latencia o rendimiento gráfico requiere scripts manuales.
  - Instalar y conectar **Infinibay Client** desde Windows/macOS/Linux todavía exige pasos técnicos.
- **Qué necesita de Infinibay:**
  - Toolbar flotante dentro de **Infinibay Client** para activar/desactivar dispositivos USB, micrófono y carpeta compartida con 1 clic.
  - Drag & drop directo de archivos hacia la ventana remota (conectado a `/mnt/client-share/`).
  - Starter Tweaks en 1 clic ("Modo Gaming / Baja Latencia", "Optimizar Windows para GPU remota").
  - Paquete descargable de conexión 1-clic para abrir su workstation desde cualquier equipo.
- **Criterio de éxito:** Enchufa su control USB, abre su workstation en 1 clic, activa el micrófono desde la barra superior y juega/edita sin tocar la terminal.

### Persona 3: IT Manager / Coordinador de Equipo
- **Perfil:** Responsable de TI o jefe de operaciones en una organización de 20–150 personas con múltiples departamentos (Finanzas, Diseño, Ingeniería, Soporte).
- **Contexto:** Debe controlar costos de hardware/energía, asignar cuotas por departamento, dar de alta nuevos ingresos rápido y rendir cuentas ante auditorías.
- **Dolores principales:**
  - VMs encendidas sin uso consumiendo RAM, CPU y VRAM cara.
  - Dar de alta a un nuevo empleado toma demasiado si no usa Blueprints + Pools de forma fluida.
  - El feed de `/events` se pierde al recargar la página (buffer volátil en memoria), impidiendo auditar qué ocurrió ayer o quién apagó una máquina.
- **Qué necesita de Infinibay:**
  - Alta de nuevos colaboradores en < 2 minutos combinando **Blueprints + Pools + Cuotas de Departamento**.
  - Reglas de auto-sleep y un **Asesor de Ahorro/Desperdicio** que detecte VMs ociosas, imágenes doradas sin usar y VRAM sobredimensionada con aplicación en 1 clic.
  - **Audit Log persistente en base de datos**, filtrable por usuario, VM, departamento y error, exportable para auditoría.
- **Criterio de éxito:** Responde "¿quién cambió qué ayer?" en 5 segundos y reduce >25% el desperdicio de RAM/VRAM sin revisar máquinas una por una.

### Persona 4: Desarrollador / Laboratorio / Educador
- **Perfil:** Ingeniero de software, investigador de seguridad, QA o docente que levanta entornos limpios de Ubuntu, Fedora o Windows para pruebas, demos o clases.
- **Contexto:** Instala dependencias experimentales, rompe configuraciones seguido y necesita volver a un estado limpio en segundos.
- **Dolores principales:**
  - Los backups completos son demasiado lentos/pesados para pruebas rápidas antes de correr un script riesgoso.
  - Clonar una VM base para probar una variante requiere recrearla desde cero o esperar una Golden Image completa.
  - Navegar entre 20 VMs, scripts de mantenimiento y departamentos con el mouse es lento.
- **Qué necesita de Infinibay:**
  - **Checkpoints instantáneos ("Guardar punto de restauración" / "Deshacer cambio")** sobre QCOW2 antes de experimentos.
  - **Clonado rápido de VM** en 1 clic para duplicar un entorno de laboratorio.
  - **Command Palette (`Ctrl+K`)** con acciones directas ("Iniciar Ubuntu-Lab", "Ejecutar script de limpieza", "Crear escritorio").
- **Criterio de éxito:** Crea un checkpoint en 2 segundos, prueba un upgrade o script agresivo, y si falla vuelve atrás con 1 clic en menos de 10 segundos.

---

## 2. Auditoría de Consistencia UI y Checklist de Estandarización

Basado en la inspección real de `frontend/src/app/**` y `frontend/src/components/**`, hoy existen componentes compartidos muy bien diseñados (`PageHeader`, `StatusChip`, `HelpSheet`, `EmptyState`, `RowContextMenu`, `DesktopListView`), pero su adopción es desigual entre pantallas.

### 2.1 Estandarización de Headers (`PageHeader` + `usePageHeader`)

**Hallazgos actuales en el código:**
- **Páginas sin `<PageHeader>` en el cuerpo:**
  - `/applications/[id]`, `/applications/new`
  - `/departments/[name]/scripts`, `/departments/[name]/scripts/[scriptId]`
  - `/identity/[id]`, `/notification`, `/profile`, `/scripts/[id]`, `/workspace`
- **Páginas con `<PageHeader>` pero SIN `usePageHeader(...)`:**
  - `/identity`, `/images`, `/infrastructure`, `/policies`, `/policies/[id]`, `/sessions`, `/sessions/[id]`, `/storage`, `/storage/[id]`
  - *Problema UX:* Como `usePageHeader` no se resetea al desmontar, navegar hacia estas páginas deja breadcrumbs o botones de ayuda obsoletos en el `GlobalHeader` provenientes de la pantalla anterior.
- **Rutas legacy/duplicadas:** `/computers`, `/computers/create`, `/templates`, `/departments/[name]/vm/[id]` conviven con `/desktops` y `/blueprints`.

**Checklist de estandarización:**
- [ ] Garantizar que **100% de las páginas autenticadas** llamen a `usePageHeader({ breadcrumbs, help })` (omitiendo `title` cuando exista `<PageHeader>` en página, para no duplicar títulos).
- [ ] Adoptar `<PageHeader title subtitle badge actions />` en `/applications/[id]`, `/applications/new`, `/departments/[name]/scripts`, `/departments/[name]/scripts/[scriptId]`, `/identity/[id]`, `/notification`, `/profile`, `/scripts/[id]` y `/workspace`.
- [ ] Agregar `usePageHeader` en `/identity`, `/images`, `/infrastructure`, `/policies`, `/policies/[id]`, `/sessions`, `/sessions/[id]`, `/storage`, `/storage/[id]`.
- [ ] Auditar y redirigir limpiamente rutas legacy (`/computers` → `/desktops`, `/templates` → `/blueprints`) para que el usuario nunca vea dos variantes visuales de la misma sección.

---

### 2.2 Estandarización de Badges de Estado (`StatusChip`)

**Hallazgos actuales en el código:**
- `frontend/src/components/common/StatusChip.jsx` ya define el vocabulario visual canónico (`online`, `degraded`, `provisioning`, `maintenance`, `offline`, `error`, `moving`, `locked`), pero hoy solo se importa directamente en `/overview` y `/departments` (y parcialmente en vistas derivadas).
- En distintas tablas, tarjetas y encabezados de VM aparecen etiquetas mezcladas (`Running` / `On`, `Paused` / `Suspended`, `Off` / `Stopped` / `Shut off`, `Starting` / `Provisioning`).

**Estándar único propuesto para toda la plataforma:**

| Estado técnico | Etiqueta UI oficial | Tono Harbor (`StatusChip`) | Pulso animado |
|---|---|---|---|
| `running` / `online` | **Running** | `success` (verde) | Sí |
| `paused` / `suspended` | **Paused** | `warning` (ámbar) | No |
| `stopped` / `shutoff` | **Off** | `neutral` (gris) | No |
| `starting` / `provisioning` | **Starting** | `info` (azul) | Sí |
| `stopping` | **Stopping** | `info` (azul) | No |
| `moving` | **Moving…** | `info` (azul) | Sí |
| `locked` (building image) | **Building image** | `warning` (ámbar) | Sí |
| `error` | **Error** | `danger` (rojo) | No |

**Checklist de estandarización:**
- [ ] Centralizar un mapper único `mapVmStatusToChip(status)` en `frontend/src/lib/vmStatus.js` y actualizar `StatusChip.jsx` para usar `Off` (o unificar `Off` vs `Stopped` en un solo criterio global).
- [ ] Reemplazar todos los `Badge` y `StatusDot` ad-hoc de estado de VM por `<StatusChip />` en:
  - [ ] Vista Tabla (`/desktops` y `DepartmentDesktopsTab`)
  - [ ] Vista Grid / Tarjetas (`DesktopListView` y `/workspace`)
  - [ ] `/overview` (resumen y lista reciente)
  - [ ] `/departments/[name]` (overview y tabs)
  - [ ] `/departments/[name]/desktops/[id]` (header de detalle de VM)
  - [ ] `/pools/[id]` y `/sessions`

---

### 2.3 Ayuda Contextual (`?` Help Drawers / `HelpSheet`)

**Hallazgos actuales en el código:**
- Existe `HelpSheet.jsx` conectado al botón `?` del `GlobalHeader`, pero hoy casi ninguna página pasa configuración `help` (solo se detecta en `/departments/[name]/desktops/[id]` y `pools/_components/help-config.jsx`).
- Para **Persona 1 (PyME)**, la ausencia de ayuda contextual en Firewall, Redes, Backups, Almacenamiento y Golden Images genera parálisis ante términos técnicos (`9p`, `VLAN`, `DHCP`, `VRAM`, `Sysprep`).

**Checklist de estandarización:**
- [ ] Crear un registro centralizado `frontend/src/lib/helpTopics.js` con fichas breves en lenguaje claro (máx. 3 secciones por vista: *¿Qué es?*, *Cuándo usarlo*, *Acción recomendada*).
- [ ] Conectar el botón `?` (`help` prop en `usePageHeader`) en todas las vistas core:
  - [ ] `/overview`
  - [ ] `/desktops` y `/desktops/new`
  - [ ] `/departments` y tabs de `/departments/[name]` (Network, Security, Shared Storage, Pools, Quotas)
  - [ ] `/blueprints`, `/images`, `/applications`, `/scripts`
  - [ ] `/infrastructure`, `/storage`, `/policies`, `/identity`, `/events`, `/settings`

---

### 2.4 Estados Vacíos con CTAs Guiados (`EmptyState`)

**Hallazgos actuales en el código:**
- `EmptyState` de `@infinibay/harbor` ya está en muchas pantallas, pero en otras faltan llamadas a la acción claras o todavía muestran tablas vacías sin explicación (ej. `/policies`, `/storage`, `/settings`, `/applications/[id]`, `/profile`, y algunos sub-tabs de detalle).

**Checklist de estandarización:**
- [ ] Toda lista o tab vacío debe usar `<EmptyState>` con:
  1. Ícono claro + título orientado a valor (no "No hay datos", sino *"Aún no tienes backups programados"*).
  2. Una línea de explicación para no técnicos.
  3. **CTA primario** directo al flujo de creación/activación (y enlace a `?` si requiere concepto previo).
- [ ] Diferenciar siempre **Estado vacío real** ("Todavía no creaste ningún escritorio") de **Estado sin resultados de filtro** ("Ningún escritorio coincide con `ubuntu`" + botón *"Limpiar filtros"*).

---

### 2.5 Paridad en Menús de Acciones (`RowContextMenu` y Action Bars)

**Hallazgos actuales en el código:**
- Hoy existen diferencias de acciones disponibles entre `/desktops` (global), `/departments/[name]` (`DepartmentDesktopsTab`), `/workspace` y `/departments/[name]/desktops/[id]`.
- *Frustración típica:* El usuario encuentra "Crear Backup", "Aplicar Tweak" o "Conectar con InfiniGPU" en una vista, pero desaparece misteriosamente al entrar desde otro menú.

**Checklist de estandarización:**
- [ ] Definir un builder único `getDesktopActions(vm, permissions, handlers)` consumido por `RowContextMenu`, tarjetas Grid y header de detalle de VM.
- [ ] Orden fijo y predecible de grupos en el menú de escritorio:
  1. **Conexión:** Conectar (InfiniGPU / Consola Web) · Descargar acceso 1-clic
  2. **Energía:** Iniciar / Pausar / Reiniciar / Apagar / Forzar apagado
  3. **Protección y laboratorio:** Guardar Checkpoint · Clonar VM · Crear Backup
  4. **Diagnóstico y administración:** Diagnosticar y reparar · Ver detalle · Mover de nodo · Eliminar (en zona destructiva con confirmación)
- [ ] Si una acción no aplica por estado (ej. *Pausar* en VM apagada) o permiso, mostrarla **deshabilitada con tooltip explicativo** en lugar de desaparecer sin aviso (salvo acciones restringidas por RBAC a usuarios finales en `/workspace`).

---

## 3. Roadmap de Features Faltantes de Alto Valor (Priorizado)

Las siguientes 8 features están ordenadas por **impacto en retención / reducción de fricción vs. esfuerzo de implementación**, listas para ejecutarse una por una aprovechando la infraestructura real de Infinibay.

### Matriz de Priorización

| Prioridad | ID | Feature | Personas Clave | Base Existente en Repo | Impacto | Esfuerzo |
|---|---|---|---|---|---|---|
| **P0** | **F1** | 1-Click "Fix It / Self-Heal" Diagnostic Center | P1, P3, P2 | `HealthCheck`, `VMHealthAlert`, `MaintenanceTask`, `infinibay-agent` | Muy Alto | Medio |
| **P0** | **F2** | Persistent Activity & Audit Log | P3, P1, P4 | Modelo `SystemEvent` ya existe en Prisma; `/events` hoy es volátil | Muy Alto | Bajo–Medio |
| **P0** | **F5** | Guided First-Run Onboarding Checklist (v2) | P1, P2 | `OnboardingBanner.jsx` ya existe en `/overview` (4 pasos básicos) | Alto | Bajo |
| **P1** | **F3** | Quick VM Cloning & Snapshot/Restore ("Undo Checkpoint") | P4, P1, P3 | `BackupService` / `libvirt` / `qcow2` | Muy Alto | Medio–Alto |
| **P1** | **F4** | Native Infinibay Client In-App Toolbar / Device Picker | P2, P1 | `infinigpu-client` (`usb.rs`, `audio.rs`, `files.rs`, `gui.rs`, `cli.rs`) | Muy Alto | Medio |
| **P1** | **F6** | Global Command Palette (`Ctrl+K`) con Acciones Directas | P4, P3, P2 | `GlobalCommandPalette.jsx` ya existe (solo navegación básica) | Alto | Bajo |
| **P2** | **F7** | Automated Cost / Resource Waste Advisor | P3, P1 | `VMRecommendation` + `FleetRecommendationsCard.jsx` | Alto | Medio |
| **P2** | **F8** | Downloadable Client Config / One-Click Connect Package | P2, P1, P3 | `ConnectHelpDialog.jsx` + `install-uri-handler.sh` + `launcher.rs` | Alto | Medio |

---

### F1: 1-Click "Fix It / Self-Heal" Diagnostic Center
- **Problema que resuelve:** Cuando algo falla (agente caído, nodo sin heartbeat, disco al 95%, carpeta compartida 9p sin montar), un usuario PyME o IT Manager pierde 30+ minutos adivinando qué revisar.
- **Personas beneficiadas:** Persona 1 (PyME), Persona 3 (IT Manager), Persona 2 (Creador).
- **Qué detecta automáticamente:**
  1. **Infinibay Agent** (`infinibay-agent`) detenido o sin heartbeat reciente en una VM encendida.
  2. Nodos desincronizados / *stale* o con servicios QEMU/KVM degradados.
  3. Presión crítica de disco (>90%) o RAM (>92%) en VM o nodo anfitrión.
  4. Montaje 9p (`/mnt/client-share` o unidad compartida de departamento) ausente o desconectado.
  5. Reglas de firewall o DHCP bloqueando conectividad básica de la VM.
- **Experiencia UX objetivo:**
  - Tarjeta de salud en `/overview` y pestaña/botón **"Diagnosticar y reparar"** en el detalle de VM (`/departments/[name]/desktops/[id]`).
  - Lista clara con semáforo: *Problema detectado → Impacto en lenguaje humano → Qué hará la reparación automática*.
  - Botón único **"Reparar automáticamente"** (y acción individual por hallazgo) con progreso en tiempo real y verificación post-fix.
- **Piezas técnicas a implementar:**
  - Backend: Servicio `SelfHealDiagnosticService` que reutilice `HealthCheck`, `VMHealthSnapshot`, `Node` e **Infinibay Agent** + mutación GraphQL `runSelfHealDiagnostics(scope, vmId)` y `applySelfHealFix(issueIds)`.
  - Frontend: Drawer/panel `SelfHealCenter` accesible desde `PageHeader` de VM y `/overview`.
- **Criterio de terminado (DoD):**
  - [ ] Detecta los 5 escenarios base en < 5 segundos.
  - [ ] Permite ejecutar auto-reparación idempotente con log de resultado y re-verificación automática.
  - [ ] Registra cada reparación en el Audit Log (F2).

---

### F2: Persistent Activity & Audit Log
- **Problema que resuelve:** Hoy `/events/page.js` mantiene un array en memoria (`EVENT_LIMIT = 100`) alimentado solo por `socketService`. Al recargar la pestaña o entrar al día siguiente, todo el historial desaparece.
- **Personas beneficiadas:** Persona 3 (IT Manager), Persona 1 (PyME), Persona 4 (Dev/Lab).
- **Experiencia UX objetivo:**
  - `/events` carga historial real desde PostgreSQL con paginación/scroll infinito + actualización en vivo vía WebSocket sin duplicados.
  - Filtros rápidos persistentes en URL: **VM / Escritorio**, **Usuario actor**, **Departamento**, **Tipo de recurso**, **Solo errores / fallos** y **Rango de fechas**.
  - Botón **"Exportar CSV / JSON"** para cumplimiento y soporte.
- **Piezas técnicas a implementar:**
  - Backend: Consolidar escritura de eventos operativos (power on/off, backups, scripts, firewall, usuarios, self-heal) en el modelo `SystemEvent` (ya presente en `backend/prisma/schema.prisma`), agregando índices por `(createdAt, resourceType, vmId, actorUserId, severity)` y query GraphQL `systemEvents(filter, pagination)`.
  - Frontend: Refactorizar `frontend/src/app/events/page.js` para hidratar desde GraphQL y fusionar eventos entrantes de `socketService` por ID.
- **Criterio de terminado (DoD):**
  - [ ] Recargar `/events` conserva todo el historial de los últimos 30–90 días.
  - [ ] Filtrar por VM, usuario y estado `error` responde en < 300 ms.
  - [ ] Política de retención configurable en `/settings`.

---

### F3: Quick VM Cloning & Snapshot/Restore ("Undo Checkpoint")
- **Problema que resuelve:** Los backups tradicionales protegen contra desastres pero son lentos para el trabajo diario. Desarrolladores, docentes y admins PyME necesitan un "Ctrl+Z" rápido antes de actualizar Windows, probar un driver o instalar software riesgoso.
- **Personas beneficiadas:** Persona 4 (Dev/Lab/Educador), Persona 1 (PyME), Persona 3 (IT Manager).
- **Experiencia UX objetivo:**
  - En el header de la VM y en `RowContextMenu`: botón **"Guardar Checkpoint"** (nombre opcional, ej. *"Antes de actualizar CUDA"*).
  - Lista compacta de checkpoints recientes con botón **"Restaurar a este punto"** (confirmación clara con advertencia de estado actual) y **"Eliminar"**.
  - Acción **"Clonar escritorio"** (1 clic: elige nombre y departamento, crea copia rápida *linked clone* o *full clone* según opción).
- **Piezas técnicas a implementar:**
  - Backend / **Infinibay Core** (`@infinibay/core`): Nuevo modelo Prisma `VMSnapshot` (nombre, descripción, tamaño, `createdBy`, `libvirtSnapshotName`, `vmId`) + operaciones `virsh snapshot-create-as` / `snapshot-revert` / `snapshot-delete` y servicio `cloneMachine`.
  - Frontend: Sección **Checkpoints** en `VMBackupsTab` (o tab dedicado) + modal ligero `QuickCloneDialog`.
- **Criterio de terminado (DoD):**
  - [ ] Crear un checkpoint toma < 10 segundos y no exige llenar formularios complejos.
  - [ ] Restaurar revierte el disco de forma confiable y actualiza el estado de la VM en UI en tiempo real.
  - [ ] Clonar una VM genera nueva MAC/hostname/IP sin colisiones DHCP.

---

### F4: Native Infinibay Client In-App Toolbar / Device Picker
- **Problema que resuelve:** **Infinibay Client** (`infinigpu-client`) ya soporta USB 3.0 (`--usb`), micrófono (`--mic`), subida de archivos (`--upload`) y carpeta compartida (`--share-dir`), pero todo depende de argumentos CLI en `cli.rs` o atajos memorizados. Esto bloquea a usuarios no técnicos y gamers/creadores.
- **Personas beneficiadas:** Persona 2 (Creador/Gamer), Persona 1 (PyME).
- **Experiencia UX objetivo:**
  - Barra superior minimalista y auto-ocultable (*floating pill / hover toolbar* en la parte superior central de `gui.rs`, activable también con hotkey).
  - Controles directos en 1 clic:
    1. **Dispositivos USB:** Menú desplegable en vivo con lista de dispositivos locales (gamepad, headset, webcam, pendrive) y toggle *Conectar / Desconectar* sin reiniciar la sesión.
    2. **Micrófono y Audio:** Toggle visual de micrófono (con indicador de estado activo/muteado) y selector de dispositivo de entrada/salida.
    3. **Archivos y Carpeta Compartida:** Botón **"Subir archivo"** (diálogo nativo OS → `/mnt/client-share/`), botón **"Compartir carpeta"** y soporte visual de **Drag & Drop** sobre la ventana.
    4. **Calidad / Estadísticas / Pantalla completa:** Toggle rápido de HUD de latencia/FPS y modo fullscreen.
- **Piezas técnicas a implementar:**
  - Rust (`infinigpu/crates/infinigpu-client/src/gui.rs`, `usb.rs`, `audio.rs`, `files.rs`): Exponer comandos runtime desde el overlay GUI hacia los canales existentes de USB redir, audio/mic y file transfer; persistir preferencias por VM localmente.
- **Criterio de terminado (DoD):**
  - [ ] Conectar/desconectar un gamepad o headset USB desde la UI sin usar `--usb`.
  - [ ] Activar/silenciar micrófono y elegir carpeta compartida en vivo sin reiniciar `infinigpu-client`.
  - [ ] Arrastrar un archivo a la ventana muestra confirmación de subida completada.

---

### F5: Guided First-Run Onboarding Checklist (v2)
- **Problema que resuelve:** El `OnboardingBanner.jsx` actual en `/overview` se detiene al lanzar el primer escritorio. Muchos usuarios dejan su primera VM sin tweaks recomendados ni backups automáticos configurados, exponiéndose a mal rendimiento o pérdida de datos desde el día 1.
- **Personas beneficiadas:** Persona 1 (PyME), Persona 2 (Creador/Gamer).
- **Experiencia UX objetivo:**
  - Checklist interactivo en `/overview` con barra de progreso y detección automática de estado real en BD:
    1. **Descargar o subir una ISO** (`/images?tab=isos`)
    2. **Crear y encender tu primer escritorio** (`/desktops/new`)
    3. **Aplicar Starter Tweaks** (enlace directo a presets recomendados de Windows/Linux en la VM recién creada)
    4. **Activar Auto-Backup** (enlace directo para crear el primer `BackupSchedule` en 1 clic)
  - Posibilidad de minimizar (colapsar a píldora discreta) o descartar permanentemente, y reabrir desde el menú `?` si se desea.
- **Piezas técnicas a implementar:**
  - Backend: Ampliar query de estado de onboarding (o incluir contadores `hasStarterTweaksApplied` y `backupSchedulesCount` en la consulta de `/overview`).
  - Frontend: Evolucionar `frontend/src/components/overview/OnboardingBanner.jsx` para reflejar los 4 pasos clave de valor real.
- **Criterio de terminado (DoD):**
  - [ ] Los 4 pasos se marcan automáticamente como completados al realizar las acciones reales.
  - [ ] Un usuario nuevo puede completar el recorrido de principio a fin en < 10 minutos sin consultar documentación externa.

---

### F6: Global Command Palette (`Ctrl+K`) con Acciones Directas
- **Problema que resuelve:** `GlobalCommandPalette.jsx` ya existe, pero hoy solo navega a páginas o abre el detalle de un recurso. Un usuario ocupado quiere ejecutar acciones en 2 segundos sin atravesar 3 pantallas.
- **Personas beneficiadas:** Persona 4 (Dev/Lab), Persona 3 (IT Manager), Persona 2 (Creador).
- **Experiencia UX objetivo:**
  - Abrir con `Ctrl+K` / `Cmd+K` desde cualquier pantalla.
  - Búsqueda unificada en: **Escritorios (VMs)**, **Departamentos**, **Tweaks / Scripts**, **Blueprints**, **Pools**, **Imágenes** y **Acciones rápidas**.
  - **Acciones ejecutables directo desde la paleta:**
    - `"Iniciar Ubuntu-Dev"` / `"Apagar Win11-Diseño"` / `"Conectar a Gaming-Rig"`
    - `"Crear escritorio"` / `"Crear checkpoint en..."` / `"Diagnosticar y reparar"`
    - `"Aplicar Tweak..."` (abre el modal preseleccionado o ejecuta con confirmación)
  - Mostrar `StatusChip` inline junto a cada escritorio para saber si está `Running` u `Off` antes de actuar.
- **Piezas técnicas a implementar:**
  - Frontend: Extender `frontend/src/components/layout/GlobalCommandPalette.jsx` para indexar Scripts/Tweaks y Pools, agregar sub-acciones contextuales por VM (respetando `myPermissions`) y conectar mutations de power/connect con toast de confirmación.
- **Criterio de terminado (DoD):**
  - [ ] Permite encender, apagar o abrir consola de cualquier VM en ≤ 3 pulsaciones de teclado.
  - [ ] Respeta estrictamente permisos RBAC (usuarios finales solo ven sus escritorios y acciones permitidas).

---

### F7: Automated Cost / Resource Waste Advisor
- **Problema que resuelve:** `FleetRecommendationsCard.jsx` y `VMRecommendation` ya resumen RAM/CPU/disco recuperable y VMs ociosas, pero faltan dos fuentes enormes de desperdicio en entornos con GPU y plantillas: **Golden Images sin uso** y **reservas de VRAM sobredimensionadas**, además de una acción masiva de 1 clic para aplicar ahorros sin editar VM por VM.
- **Personas beneficiadas:** Persona 3 (IT Manager), Persona 1 (PyME).
- **Experiencia UX objetivo:**
  - Panel dedicado (accesible desde `FleetRecommendationsCard` en `/overview` y `/infrastructure`) agrupado en 4 categorías accionables:
    1. **VMs encendidas ociosas** → *"Apagar o activar auto-sleep (30 min)"* en 1 clic.
    2. **Golden Images huérfanas / obsoletas** (no usadas por ningún Blueprint ni Pool en >30 días) → *"Archivar / Eliminar y liberar X GB"*.
    3. **Reservas de VRAM sobredimensionadas** (pico de uso <35% en últimos 7 días) → *"Ajustar perfil elástico de VRAM"* en 1 clic.
    4. **RAM / vCPU sobreasignados** → *"Aplicar tamaño recomendado en próximo reinicio"*.
  - Resumen superior de impacto estimado (*"Puedes liberar 24 GB RAM, 8 GB VRAM y 180 GB de disco"*).
- **Piezas técnicas a implementar:**
  - Backend: Agregar analizadores `UnusedGoldenImageAnalyzer` y `OversizedVramAnalyzer` al motor de `VMRecommendation`, más mutación `applyRecommendationBatch(ids)` con preview seguro.
  - Frontend: Expandir `FleetRecommendationsCard.jsx` + vista/drawer de revisión con botón **"Aplicar seleccionadas"**.
- **Criterio de terminado (DoD):**
  - [ ] Detecta y cuantifica al menos las 4 categorías de desperdicio con datos reales de métricas.
  - [ ] Ninguna acción destructiva (como borrar una Golden Image) se ejecuta sin confirmación explícita; las optimizaciones reversibles (auto-sleep, VRAM elástica) se aplican en 1 clic.

---

### F8: Downloadable Client Config / One-Click Connect Package
- **Problema que resuelve:** Hoy un usuario no técnico que quiere conectarse desde su laptop Windows, Linux o macOS debe instalar binarios, registrar el URI handler (`install-uri-handler.sh`) y entender URLs/tokens. Si el onboarding del usuario final falla en este punto, el escritorio remoto no se adopta.
- **Personas beneficiadas:** Persona 2 (Creador/Gamer), Persona 1 (PyME), Persona 3 (IT Manager).
- **Experiencia UX objetivo:**
  - En `/workspace`, `/desktops` y `ConnectHelpDialog.jsx`: botón **"Conectar en 1 clic"** con detección automática del SO del navegador (Windows / Linux / macOS):
    1. **Si ya tiene el cliente instalado:** Lanza directamente `infinibay://connect?...` (con soporte legacy `infinigpu://...`) con token de sesión efímero y configuración recomendada (audio, resolución, carpeta compartida).
    2. **Si es su primera vez:** Descarga un **paquete listo para usar** (instalador + archivo `.infinibay` preconfigurado con el servidor y su escritorio, o acceso directo firmado) que registra el manejador y conecta automáticamente al hacer doble clic.
  - Opción para que el IT Manager copie un **enlace mágico de configuración** (con expiración) para enviar por Slack/correo al nuevo empleado.
- **Piezas técnicas a implementar:**
  - Backend: Endpoint autenticado para generar archivos de configuración `.infinibay` (JSON firmado con URL del host, ID de VM, parámetros recomendados y token de intercambio de corta duración — nunca credenciales permanentes en texto plano).
  - Cliente Rust (`infinigpu-client`): Soporte para abrir archivos `.infinibay` por asociación de archivo/doble clic + instaladores empaquetados (MSI/EXE para Windows, AppImage/.deb para Linux, DMG para macOS).
  - Frontend: Mejorar `ConnectHelpDialog.jsx` con flujo guiado de 2 pasos (*1. Descargar cliente → 2. Abrir escritorio*).
- **Criterio de terminado (DoD):**
  - [ ] Un usuario final en Windows o Linux conecta a su escritorio con GPU en < 2 minutos sin abrir terminal.
  - [ ] Los archivos descargados no exponen contraseñas permanentes y caducan automáticamente si contienen token de sesión.

---

## 4. Plan de Ejecución Sugerido (Secuencia por Sprints)

Para maximizar impacto visible rápido sin bloquear la arquitectura:

1. **Sprint 1 — Base de Consistencia y Confianza (Quick Wins):**
   - [ ] Auditoría UI: `PageHeader` + `usePageHeader` en todas las páginas + `StatusChip` unificado.
   - [ ] **F5** (Onboarding Checklist v2 en `/overview`).
   - [ ] **F6** (Acciones directas en `Ctrl+K` Command Palette).
2. **Sprint 2 — Operación y Soporte Sin Fricción:**
   - [ ] **F2** (Persistent Activity & Audit Log sobre `SystemEvent`).
   - [ ] **F1** (1-Click "Fix It / Self-Heal" Diagnostic Center).
   - [ ] Auditoría UI: `HelpSheet` (`?`) en vistas core + paridad de `RowContextMenu`.
3. **Sprint 3 — Diferenciación Diaria para Labs y Workstations GPU:**
   - [ ] **F3** (Quick VM Cloning & Undo Checkpoints).
   - [ ] **F4** (Toolbar in-app y Device Picker en `infinigpu-client`).
4. **Sprint 4 — Escala Empresarial y Adopción Masiva:**
   - [ ] **F7** (Automated Cost / Resource Waste Advisor con VRAM y Golden Images).
   - [ ] **F8** (Downloadable Client Config / One-Click Connect Package).

---

*Última actualización: basado en el estado actual del repositorio Infinibay (`frontend/`, `backend/prisma/schema.prisma`, `infinigpu/crates/infinigpu-client/`).*
