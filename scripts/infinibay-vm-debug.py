#!/usr/bin/env python3
"""Infinibay Permanent VM & vGPU Debugging CLI.

Reusable operator/developer tool for inspecting, profiling, deploying guest
drivers, capturing live thumbnails, and running conformance suites against
running Hyperion/Helios/InfiniGPU VMs without rewriting one-off scripts.

Examples:
  ./scripts/infinibay-vm-debug.py status --vm <VM_ID>
  ./scripts/infinibay-vm-debug.py ps --vm <VM_ID> "Get-Process dwm"
  ./scripts/infinibay-vm-debug.py screenshot --vm <VM_ID> -o /tmp/desk.png
  ./scripts/infinibay-vm-debug.py profile --vm <VM_ID> --duration 3.0 --interval 0.1
  ./scripts/infinibay-vm-debug.py deploy-umd11 --vm <VM_ID> --reboot
  ./scripts/infinibay-vm-debug.py conformance --vm <VM_ID>
  ./scripts/infinibay-vm-debug.py logs --vm <VM_ID>
  ./scripts/infinibay-vm-debug.py power --vm <VM_ID> cycle
"""

import argparse
import base64
import gzip
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
import urllib.request

DEFAULT_GQL_URL = os.environ.get("INFINIBAY_GQL_URL", "http://localhost:8080/graphql")
DEFAULT_EMAIL = os.environ.get("INFINIBAY_EMAIL", "admin@infinibay.local")
DEFAULT_PASSWORD = os.environ.get("INFINIBAY_PASSWORD", "password")
REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def gql(query, variables=None, token=None, url=DEFAULT_GQL_URL, timeout=60):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = f"Bearer {token}"
    req = urllib.request.Request(
        url,
        data=json.dumps({"query": query, "variables": variables or {}}).encode(),
        headers=headers,
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        data = json.loads(resp.read().decode())
    if "errors" in data:
        raise RuntimeError(f"GraphQL error: {data['errors']}")
    return data["data"]


def login(url=DEFAULT_GQL_URL, email=DEFAULT_EMAIL, password=DEFAULT_PASSWORD):
    res = gql(
        "mutation($e:String!,$p:String!){login(email:$e,password:$p){token}}",
        {"e": email, "p": password},
        url=url,
    )
    return res["login"]["token"]


def get_helios_vms():
    out = subprocess.check_output(
        ["docker", "exec", "infinibay-helios-host", "curl", "-s", "http://127.0.0.1:9454/v1/vms"],
        text=True,
    )
    data = json.loads(out) if out.strip() else []
    return data.get("vms", data) if isinstance(data, dict) else data


def resolve_vm_id(explicit_vm):
    if explicit_vm:
        return explicit_vm
    env_vm = os.environ.get("INFINIBAY_VM_ID")
    if env_vm:
        return env_vm
    vms = get_helios_vms()
    if len(vms) == 1:
        return vms[0].get("vm_id") or vms[0].get("id")
    raise SystemExit("Specify --vm <VM_ID> (or set INFINIBAY_VM_ID); active VMs: " + json.dumps([v.get("vm_id") for v in vms]))


def get_helios_vm(vm_id):
    for vm in get_helios_vms():
        if vm.get("vm_id") == vm_id or vm.get("id") == vm_id:
            return vm
    return {}


def run_ps(vm_id, ps_cmd, token, url=DEFAULT_GQL_URL):
    enc = base64.b64encode(ps_cmd.encode("utf-16le")).decode()
    r = gql(
        "mutation($id:String!,$cmd:String!){executeCommand(id:$id,command:$cmd){success message response}}",
        {"id": vm_id, "cmd": f"powershell.exe -NoProfile -NonInteractive -EncodedCommand {enc}"},
        token=token,
        url=url,
    )["executeCommand"]
    if not r["success"]:
        raise RuntimeError(f"PowerShell execution failed: {r}")
    return (r.get("response") or "").strip()


def push_file(vm_id, local_path, remote_path, token, url=DEFAULT_GQL_URL, chunk_size=11000):
    raw = open(local_path, "rb").read()
    sha = hashlib.sha256(raw).hexdigest().upper()
    gz = gzip.compress(raw, compresslevel=9)
    b64 = base64.b64encode(gz).decode()
    b64_path = remote_path + ".gz.b64"
    run_ps(
        vm_id,
        f"Remove-Item -Force -ErrorAction SilentlyContinue '{b64_path}','{remote_path}'; "
        f"New-Item -ItemType File -Force '{b64_path}' | Out-Null",
        token,
        url,
    )
    total = (len(b64) + chunk_size - 1) // chunk_size
    for i in range(0, len(b64), chunk_size):
        chunk = b64[i : i + chunk_size]
        run_ps(vm_id, f"[IO.File]::AppendAllText('{b64_path}', '{chunk}')", token, url)
    ps_decode = f"""
$b64 = [IO.File]::ReadAllText('{b64_path}')
$gzBytes = [Convert]::FromBase64String($b64)
$ms = New-Object IO.MemoryStream(,$gzBytes)
$gz = New-Object IO.Compression.GzipStream($ms, [IO.Compression.CompressionMode]::Decompress)
$fs = [IO.File]::Create('{remote_path}')
$gz.CopyTo($fs)
$fs.Close(); $gz.Close(); $ms.Close()
Remove-Item -Force '{b64_path}'
(Get-FileHash '{remote_path}' -Algorithm SHA256).Hash
"""
    got_sha = run_ps(vm_id, ps_decode, token, url).strip().upper()
    if got_sha != sha:
        raise RuntimeError(f"SHA-256 mismatch for {remote_path}: got {got_sha}, expected {sha}")
    print(f"Pushed {os.path.basename(local_path)} ({len(raw)} B, {total} chunks) -> {remote_path} [SHA={got_sha[:16]}...]")


def cmd_status(args):
    vm_id = resolve_vm_id(args.vm)
    vm = get_helios_vm(vm_id)
    print(json.dumps(vm, indent=2))


def cmd_ps(args):
    vm_id = resolve_vm_id(args.vm)
    tok = login(args.url)
    print(run_ps(vm_id, args.command, tok, args.url))


def cmd_push(args):
    vm_id = resolve_vm_id(args.vm)
    tok = login(args.url)
    push_file(vm_id, args.local, args.remote, tok, args.url)


def cmd_screenshot(args):
    vm_id = resolve_vm_id(args.vm)
    payload = json.dumps({"width": args.width, "height": args.height})
    raw = subprocess.check_output(
        [
            "docker", "exec", "infinibay-infinigpu-host",
            "curl", "-s", "-X", "POST", "-H", "Content-Type: application/json",
            "-d", payload, f"http://127.0.0.1:9444/vm/{vm_id}/thumbnail",
        ]
    )
    with open(args.output, "wb") as f:
        f.write(raw)
    print(f"Saved {args.output} ({len(raw)} bytes, magic={raw[:8]!r})")


def cmd_profile(args):
    vm_id = resolve_vm_id(args.vm)
    steps = max(1, int(args.duration / args.interval))
    prev = get_helios_vm(vm_id)
    t_prev = time.monotonic()
    print(f"{'dt_ms':>6} {'dDraw':>6} {'dSub':>6} {'dRead':>6} {'dPres':>6} {'dDisp':>6} {'estFPS':>7} {'fault':>6}")
    for _ in range(steps):
        time.sleep(args.interval)
        cur = get_helios_vm(vm_id)
        t_now = time.monotonic()
        dt = (t_now - t_prev) * 1000.0
        d_draw = cur.get("draws_executed", 0) - prev.get("draws_executed", 0)
        d_sub = cur.get("queue_submits", 0) - prev.get("queue_submits", 0)
        d_read = cur.get("gpu_readbacks_executed", 0) - prev.get("gpu_readbacks_executed", 0)
        d_pres = cur.get("wddm_presents_executed", 0) - prev.get("wddm_presents_executed", 0)
        d_disp = cur.get("dispatches_executed", 0) - prev.get("dispatches_executed", 0)
        fault = cur.get("faulted_queues_mask", 0)
        fps = (d_pres * 1000.0 / dt) if dt > 0 else 0.0
        if args.all or d_draw or d_sub or d_read or d_pres or d_disp or fault:
            print(f"{dt:6.1f} {d_draw:6d} {d_sub:6d} {d_read:6d} {d_pres:6d} {d_disp:6d} {fps:7.1f} {fault:6d}", flush=True)
        prev, t_prev = cur, t_now


def cmd_conformance(args):
    vm_id = resolve_vm_id(args.vm)
    tok = login(args.url)
    exes = ["test_d3d11_d2d_dwrite.exe", "test_d3d11_d2d_dwrite_32.exe"]
    failed = False
    for exe in exes:
        out = run_ps(
            vm_id,
            f"$p='C:\\Windows\\Temp\\{exe}'; if (Test-Path $p) {{ & $p 2>&1 | Out-String; Write-Output \"EXIT=$LASTEXITCODE\" }} else {{ Write-Output \"MISSING:$p\" }}",
            tok,
            args.url,
        )
        print(f"=== {exe} ===\n{out}")
        if "EXIT=0" not in out:
            failed = True
    if failed:
        sys.exit(1)


def cmd_deploy_umd11(args):
    args.which = "umd11"
    cmd_deploy_drivers(args)


def cmd_deploy_drivers(args):
    vm_id = resolve_vm_id(args.vm)
    wanted = [w.strip().lower() for w in args.which.split(",") if w.strip()]
    if "all" in wanted:
        wanted = ["umd11", "umd12", "ogl"]
    driver_map = {
        "umd11": ("helios-umd11", "helios_umd11.dll", "helios_umd11_32.dll"),
        "umd12": ("helios-umd12", "helios_umd12.dll", "helios_umd12_32.dll"),
        "ogl": ("helios-ogl", "helios_ogl.dll", "helios_ogl_32.dll"),
    }
    bundles = [
        os.path.join(REPO_ROOT, "helios", "build", "windows-guest-bundle"),
        "/home/andres/Proyects/infinibay-v023-clean-test/infinibay-v0.2.3/helios/build/windows-guest-bundle",
    ]
    tok = login(args.url)
    ps_lines = [
        "$ErrorActionPreference = 'Stop'",
        "function Replace-File($src, $dst) {",
        "    if (Test-Path $dst) { Move-Item -Force $dst \"$dst.old.$(Get-Random)\" }",
        "    Copy-Item -Force $src $dst",
        "    Write-Output \"Installed $dst -> $((Get-FileHash $dst -Algorithm SHA256).Hash.Substring(0,16))\"",
        "}",
    ]
    for key in wanted:
        pkg, dll64, dll32 = driver_map[key]
        build_dir = os.path.join(REPO_ROOT, "helios", "dm", pkg, "build")
        for fn in [dll64, dll32]:
            src = os.path.join(build_dir, fn)
            for b in bundles:
                if os.path.isdir(b):
                    shutil.copy2(src, os.path.join(b, fn))
                    print(f"Staged {fn} -> {b}")
        tmp64 = rf"C:\Windows\Temp\{dll64}.new"
        tmp32 = rf"C:\Windows\Temp\{dll32}.new"
        push_file(vm_id, os.path.join(build_dir, dll64), tmp64, tok, args.url)
        push_file(vm_id, os.path.join(build_dir, dll32), tmp32, tok, args.url)
        ps_lines.append(f"Replace-File '{tmp64}' 'C:\\Windows\\System32\\{dll64}'")
        ps_lines.append(f"Replace-File '{tmp32}' 'C:\\Windows\\SysWOW64\\{dll32}'")
        ps_lines.append(
            f"Get-ChildItem 'C:\\Windows\\System32\\DriverStore\\FileRepository' -Directory -Filter 'helios_kmd*' | ForEach-Object {{"
            f" $d=$_.FullName;"
            f" if (Test-Path \"$d\\{dll64}\") {{ Replace-File '{tmp64}' \"$d\\{dll64}\" }};"
            f" if (Test-Path \"$d\\{dll32}\") {{ Replace-File '{tmp32}' \"$d\\{dll32}\" }}"
            f" }}"
        )
        ps_lines.append(f"Remove-Item -Force '{tmp64}','{tmp32}'")
    ps_lines.append("shutdown.exe /r /t 1 /f" if args.reboot else "Write-Output 'NO_REBOOT'")
    print(run_ps(vm_id, "\n".join(ps_lines), tok, args.url))


def cmd_logs(args):
    print("=== infinibay-helios-host (last 25) ===")
    subprocess.run(["docker", "logs", "--tail", "25", "infinibay-helios-host"], check=False)
    print("\n=== infinibay-infinigpu-host (last 25) ===")
    subprocess.run(["docker", "logs", "--tail", "25", "infinibay-infinigpu-host"], check=False)
    print("\n=== dmesg NVRM/Xid (last 10) ===")
    subprocess.run("dmesg -T 2>/dev/null | grep -iE 'NVRM|Xid' | tail -n 10 || true", shell=True, check=False)
    if args.vm:
        vm_id = resolve_vm_id(args.vm)
        tok = login(args.url)
        print("\n=== Windows Application Errors (last 15m) ===")
        ps = r"""
Get-WinEvent -FilterHashtable @{LogName='Application'; Level=2; StartTime=(Get-Date).AddMinutes(-15)} -MaxEvents 10 -ErrorAction SilentlyContinue |
  ForEach-Object { "[$($_.TimeCreated.ToString('HH:mm:ss'))] $($_.ProviderName): $(($_.Message -replace '\r?\n',' ').Substring(0, [Math]::Min(240, $_.Message.Length)))" }
"""
        print(run_ps(vm_id, ps, tok, args.url))


def cmd_power(args):
    vm_id = resolve_vm_id(args.vm)
    tok = login(args.url)
    if args.action == "off":
        print(gql("mutation($id:String!){forcePowerOff(id:$id){success message}}", {"id": vm_id}, tok, args.url))
    elif args.action == "on":
        print(gql("mutation($id:String!){powerOn(id:$id){success message}}", {"id": vm_id}, tok, args.url))
    elif args.action == "cycle":
        print(gql("mutation($id:String!){forcePowerOff(id:$id){success message}}", {"id": vm_id}, tok, args.url))
        time.sleep(4)
        print(gql("mutation($id:String!){powerOn(id:$id){success message}}", {"id": vm_id}, tok, args.url))


def main():
    p = argparse.ArgumentParser(description="Infinibay Permanent VM & vGPU Debugging CLI")
    p.add_argument("--url", default=DEFAULT_GQL_URL, help="GraphQL endpoint URL")
    sub = p.add_subparsers(dest="subcmd", required=True)

    s = sub.add_parser("status", help="Show Helios /v1/vms counters for a VM")
    s.add_argument("--vm", default=None)
    s.set_defaults(func=cmd_status)

    s = sub.add_parser("ps", help="Run PowerShell command inside Windows VM")
    s.add_argument("--vm", default=None)
    s.add_argument("command")
    s.set_defaults(func=cmd_ps)

    s = sub.add_parser("push", help="Push local file to Windows VM with gzip+SHA256 verification")
    s.add_argument("--vm", default=None)
    s.add_argument("local")
    s.add_argument("remote")
    s.set_defaults(func=cmd_push)

    s = sub.add_parser("screenshot", help="Capture live PNG thumbnail from infinigpu-host")
    s.add_argument("--vm", default=None)
    s.add_argument("-o", "--output", required=True)
    s.add_argument("--width", type=int, default=1280)
    s.add_argument("--height", type=int, default=720)
    s.set_defaults(func=cmd_screenshot)

    s = sub.add_parser("profile", help="Sample Helios draw/submit/readback/present counters")
    s.add_argument("--vm", default=None)
    s.add_argument("--duration", type=float, default=3.0)
    s.add_argument("--interval", type=float, default=0.1)
    s.add_argument("--all", action="store_true", help="Print idle intervals too")
    s.set_defaults(func=cmd_profile)

    s = sub.add_parser("conformance", help="Run x64 + x86-32 D3D11/D2D/DWrite conformance suites")
    s.add_argument("--vm", default=None)
    s.set_defaults(func=cmd_conformance)

    s = sub.add_parser("deploy-umd11", help="Stage + deploy x64 & x86 helios_umd11.dll into VM")
    s.add_argument("--vm", default=None)
    s.add_argument("--reboot", action="store_true")
    s.set_defaults(func=cmd_deploy_umd11)

    s = sub.add_parser("deploy-drivers", help="Stage + deploy Windows guest DLLs (umd11,umd12,ogl or all)")
    s.add_argument("--vm", default=None)
    s.add_argument("--which", default="all", help="Comma-separated: umd11,umd12,ogl or all")
    s.add_argument("--reboot", action="store_true")
    s.set_defaults(func=cmd_deploy_drivers)

    s = sub.add_parser("logs", help="Show helios-host, infinigpu-host, dmesg NVRM, and optional Windows App errors")
    s.add_argument("--vm", default=None)
    s.set_defaults(func=cmd_logs)

    s = sub.add_parser("power", help="Power control a VM via GraphQL (on|off|cycle)")
    s.add_argument("--vm", default=None)
    s.add_argument("action", choices=["on", "off", "cycle"])
    s.set_defaults(func=cmd_power)

    args = p.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
