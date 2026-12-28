# Infinibay IT Administrator Guide

This guide walks IT administrators through day-to-day management of Infinibay—from organizing teams and operating system images to delivering ready-to-use virtual desktops to employees.

---

## 1. Departments

**Where to find it:** `/departments`

Departments mirror your company's organizational structure (such as *Engineering*, *Finance*, or *Design*). Each department acts as an administrative and network boundary:

- **Isolated virtual networking:** Desktops in a department share a dedicated virtual bridge/network so teams stay segmented from one another.
- **Resource governance:** Group users, blueprints, and desktops by department to keep capacity planning clear and prevent one team from crowding out another.

**Recommended first step:** Create at least one department (for example, `General` or `Engineering`) before creating blueprints or desktops.

---

## 2. Images & ISOs

**Where to find it:** `/images`

Before launching virtual desktops, add the operating systems your organization uses under **Images & ISOs**:

- **Linux (Ubuntu & Fedora):** Upload official Ubuntu Desktop/Server or Fedora Workstation ISOs, or select supported cloud/golden images for rapid provisioning.
- **Windows:** Upload your licensed Windows 10/11 or Windows Server installation ISO. Infinibay stores uploaded ISOs persistently in `/opt/infinibay/iso/permanent` (backed by the `infinibay_data` Docker volume).

> **Tip:** Keep one vetted, up-to-date base image per OS family (e.g., *Ubuntu 24.04 LTS*, *Fedora Workstation*, *Windows 11 Enterprise*) so blueprints stay consistent and easy to patch.

---

## 3. Blueprints

**Where to find it:** `/blueprints`

A **Blueprint** is a reusable recipe for a virtual desktop. Instead of configuring hardware and OS settings for every employee, define a blueprint once and reuse it across individuals or pools.

A blueprint defines:
- **Operating System:** Which image or ISO from *Images & ISOs* to use.
- **Compute Resources:** vCPU count, RAM allocation, and virtual disk size.
- **Graphics / InfiniGPU:** Standard virtual display or hardware-accelerated GPU sharing (on hosts initialized with `./infinibay-init.sh --gpu`).
- **Department & Startup Scripts:** Default network/department placement and optional first-boot automation scripts (from `/scripts`).

*Example blueprints:*
- **Standard Office (Ubuntu / Windows):** 4 vCPU, 8 GB RAM, 60 GB disk
- **Developer Workstation (Fedora / Ubuntu):** 8 vCPU, 16 GB RAM, 120 GB disk
- **CAD / AI Workstation (InfiniGPU):** 8 vCPU, 32 GB RAM, GPU enabled

---

## 4. Desktops & Pools

**Where to find them:** `/desktops` and `/pools`

Infinibay supports two provisioning models depending on how your staff work:

### Dedicated Desktops (`/desktops`)
Best for employees who need a persistent personal machine with their own files, installed tools, and settings.
- Create a desktop from a Blueprint, assign it to a user and department, and start/stop/restart it from the console.
- Inspect live status, resource usage, and session activity at a glance.

### Desktop Pools (`/pools`)
Best for shift workers, classrooms, contractors, or large teams that share a uniform workstation configuration.
- Define a pool backed by a Blueprint with target capacity (minimum/maximum desktops).
- Assign a department or group of users; Infinibay handles provisioning and allocating available desktops automatically.

---

## 5. Employee Workspace

**Where to find it:** `/workspace`

Employees do not need access to the IT Admin Console. When a standard user signs in, they are directed to **Workspace (`/workspace`)**:

- Shows only the virtual desktops and pools assigned to that employee.
- Provides one-click **Start**, **Connect**, and **Restart** actions directly in the web browser—or via **Infinibay Client** (*powered by InfiniGPU*) for GPU-accelerated desktops using `infinibay://` 1-click links.
- Keeps the day-to-day experience clean and distraction-free.

---

## 6. Users & RBAC Policies

**Where to find them:** `/users` and `/policies`

### Managing Users (`/users`)
- Create local user accounts, assign users to Departments, and manage account status (active/disabled) or password resets.
- For organizations using an external corporate directory, configure directory integration under `/identity`.

### Role-Based Access Control (`/policies`)
Use **Policies (`/policies`)** to enforce least-privilege administration:
- **Super Administrator:** Full control over infrastructure, policies, users, and system settings.
- **Department / Operations Roles:** Grant scoped permissions (for example, allowing helpdesk staff to restart desktops or manage a specific department without exposing global security settings).
- **Employee (Standard User):** Access restricted to `/workspace` and their own assigned desktops.

> **Best Practice:** Keep Super Administrator accounts limited to a small number of named IT personnel and use custom RBAC policies for day-to-day helpdesk operations.

---

## 7. Backups

Infinibay protects your control-plane database automatically out of the box:

- **Automated PostgreSQL Backups:** The `infinibay-pg-backup` container runs `pg_dump` on a schedule (every 24 hours by default) and writes compressed `.sql.gz` archives to the `infinibay_pgbackups` Docker volume.
- **Retention:** Backups older than **14 days** are pruned automatically. You can tune the schedule and retention in `.env`:

```env
PG_BACKUP_RETENTION_DAYS=14
PG_BACKUP_INTERVAL_SECONDS=86400
```

- **Persistent Storage Volumes:** In addition to `infinibay_pgbackups`, ensure your host backup strategy includes off-host copies of:
  - `infinibay_pgbackups` (database dumps)
  - `infinibay_data` (ISOs, wallpapers, configuration assets under `/opt/infinibay`)
  - `infinibay_core_data` (**Infinibay Core** VM virtual disks under `/var/lib/infinibay`)
  - `.env` (encrypted secrets required to decrypt directory credentials and sign tokens — store securely in your secrets manager)

For step-by-step restore instructions, see the **[Upgrade & Recovery Guide](./UPGRADE_AND_RECOVERY.md)**.
