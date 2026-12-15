#!/usr/bin/env python3
"""Build both OHOS kernels from unpacked, fixed-version upstream source trees."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess

ROOT = Path(__file__).resolve().parent.parent


def run(args, source, env=None):
    subprocess.run([str(arg) for arg in args], cwd=source, env=env, check=True)


def patch(path, old, new):
    content = path.read_text()
    if new in content:
        return
    if old not in content:
        raise RuntimeError(f"Patch anchor missing in {path}: {old[:70]}")
    path.write_text(content.replace(old, new, 1))


def prepare_source(source):
    bridge = source / 'ohosbridge'
    bridge.mkdir(exist_ok=True)
    for file in (ROOT / 'tools/ohosbridge').glob('*'):
        if file.suffix in ('.go', '.c'):
            shutil.copy2(file, bridge / file.name)
    patch(source / 'option/tun.go', 'type TunInboundOptions struct {',
          'type TunInboundOptions struct {\n FileDescriptor int `json:"file_descriptor,omitempty"`')
    inbound = source / 'protocol/tun/inbound.go'
    content = inbound.read_text()
    if 'FileDescriptor: options.FileDescriptor,' not in content:
        content, count = re.subn(r'(Name:\s+options.InterfaceName,)',
                                r'\1\n FileDescriptor: options.FileDescriptor,', content, count=1)
        if count != 1:
            raise RuntimeError('TUN fd patch anchor missing')
        inbound.write_text(content)
    patch(source / 'route/network.go', 'type NetworkManager struct {',
          'var DisableNetworkMonitor bool\n\ntype NetworkManager struct {')
    network = source / 'route/network.go'
    content = network.read_text()
    if 'if DisableNetworkMonitor {' not in content:
        patch(network, '\tif options.DefaultNetworkStrategy != nil {',
              '\tif DisableNetworkMonitor { return nm, nil }\n\tif options.DefaultNetworkStrategy != nil {')
    for file in (ROOT / 'tools/warpmasque-port').rglob('*.go'):
        destination = source / file.relative_to(ROOT / 'tools/warpmasque-port')
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_text(re.sub(r'C\.TypeMASQUE\b', 'C.TypeWARPMASQUE', file.read_text()))
    proxy = source / 'constant/proxy.go'
    if 'TypeWARPMASQUE' not in proxy.read_text():
        with proxy.open('a') as output:
            output.write('\nconst TypeWARPMASQUE = "warp-masque"\n')
    patch(source / 'include/registry.go', '\tmasque.RegisterEndpoint(registry)',
          '\tmasque.RegisterEndpoint(registry)\n\tregisterWARPMASQUEEndpoint(registry)')


def local_dependency(go, source, name, env):
    module = json.loads(subprocess.check_output([go, 'list', '-m', '-json', name], cwd=source, env=env))
    if 'Dir' not in module.get('Replace', module):
        run([go, 'mod', 'download', name], source, env)
        module = json.loads(subprocess.check_output([go, 'list', '-m', '-json', name], cwd=source, env=env))
    directory = Path(module.get('Replace', module)['Dir'])
    destination = source / 'ohos-deps' / name.rsplit('/', 1)[-1]
    if not destination.exists():
        shutil.copytree(directory, destination)
        for file in destination.rglob('*'):
            if file.is_file():
                file.chmod(file.stat().st_mode | 0o200)
    run([go, 'mod', 'edit', f'-replace={name}={destination}'], source, env)
    return destination


def prepare_dependencies(go, source, env):
    tun = local_dependency(go, source, 'github.com/sagernet/sing-tun', env)
    udp = tun / 'udp_egress.go'
    content = udp.read_text()
    content = content.replace('if p.finderElement != nil {', 'if p.finderElement != nil && p.interfaceFinder != nil {')
    content = content.replace('if p.finderElement == nil {', 'if p.finderElement == nil && p.interfaceFinder != nil {')
    content = content.replace('defaultInterface := p.interfaceMonitor.DefaultInterface()\n\tif defaultInterface != nil {\n\t\tp.anchorInterfaceIndex = defaultInterface.Index\n\t}',
                              'if p.interfaceMonitor != nil {\n defaultInterface := p.interfaceMonitor.DefaultInterface()\n if defaultInterface != nil { p.anchorInterfaceIndex = defaultInterface.Index }\n }')
    content = content.replace('if p.interfaceMonitor.DefaultInterface() == nil {',
                              'if p.interfaceMonitor == nil || p.interfaceMonitor.DefaultInterface() == nil {')
    content = content.replace('if !p.isExempt() {', 'if !p.isExempt() && p.interfaceFinder != nil {')
    udp.write_text(content)
    gvisor = local_dependency(go, source, 'github.com/sagernet/gvisor', env)
    endpoint = gvisor / 'pkg/tcpip/link/fdbased/endpoint.go'
    patch_gvisor_socket_detection(endpoint)
    wireguard = local_dependency(go, source, 'github.com/sagernet/wireguard-go', env)
    for filename, signature, result in [
        ('features_linux.go', 'func supportsUDPOffload(conn *net.UDPConn) (txOffload, rxOffload bool) {', 'return false, false'),
        ('sticky_linux.go', 'func setSrcControl(control *[]byte, ep *StdNetEndpoint) {', 'return'),
    ]:
        file = wireguard / 'conn' / filename
        patch(file, signature, signature + '\n // OHOS rejects UDP GSO/PKTINFO control messages.\n ' + result)


def patch_gvisor_socket_detection(endpoint):
    """OHOS permits TUN I/O but denies its metadata; retain all other errors."""
    content = endpoint.read_text()
    marker = '// OHOS TUN metadata permission fallback'
    if marker in content:
        return
    # Both upstream forms exist; fail the build if a dependency changes again.
    pattern = (r'(if err := unix\.Fstat\(fd, &stat\); err != nil \{\s*)'
               r'(return false, (?:err|fmt\.Errorf\("unix\.Fstat\(%v,\.\.\.\) failed: %v", fd, err\)))')
    def replacement(match):
        return (match[1] + marker + '\n'
                '\t\tif err == unix.EPERM || err == unix.EACCES {\n'
                '\t\t\treturn false, nil\n\t\t}\n\t\t' + match[2])
    content, count = re.subn(pattern, replacement, content)
    if count != 1:
        raise RuntimeError(f'Expected one gVisor IsSocketFD patch anchor in {endpoint}, got {count}')
    endpoint.write_text(content)


def runtime_overlay(go, source, env):
    goroot = Path(subprocess.check_output([go, 'env', 'GOROOT'], env=env, text=True).strip())
    files = ['rt0_linux_arm64.s', 'tls_arm64.s', 'ohos_tls.go']
    for name in files[:2]:
        if not (goroot / 'src/runtime' / name).is_file():
            raise RuntimeError('Cannot locate Go runtime file: ' + name)
    overlay = source / 'ohos-go-overlay.json'
    overlay.write_text(json.dumps({'Replace': {
        str(goroot / 'src/runtime' / name): str(ROOT / 'tools/go-runtime' / name)
        for name in files
    }}))
    return overlay


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--official-source', type=Path, required=True)
    parser.add_argument('--ref1nd-source', type=Path, required=True)
    parser.add_argument('--sdk', type=Path, default=Path('/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony'))
    parser.add_argument('--output-dir', type=Path, default=ROOT / 'harmony/Demo/entry/libs/arm64-v8a')
    args = parser.parse_args()
    go = shutil.which('go')
    if not go:
        raise RuntimeError('Go is required')
    ndk = args.sdk.resolve() / 'native'
    clang = ndk / 'llvm/bin/clang'
    archiver = ndk / 'llvm/bin/llvm-ar'
    args.output_dir.mkdir(parents=True, exist_ok=True)
    for source, variant, version, filename in [
        (args.official_source, 'official', '1.15.0-alpha.17', 'libsbbridge_official.a'),
        (args.ref1nd_source, 'ref1nd', '1.15.0-alpha.17-reF1nd', 'libsbbridge.a'),
    ]:
        source = source.resolve()
        print(f'Building {variant} from {source}', flush=True)
        env = dict(os.environ, GOTOOLCHAIN='local')
        prepare_source(source)
        prepare_dependencies(go, source, env)
        target_flags = f'--target=aarch64-linux-ohos --sysroot={ndk / "sysroot"}'
        env.update(GOOS='linux', GOARCH='arm64', CGO_ENABLED='1', CC=str(clang),
                   CGO_CFLAGS=target_flags + ' -D__MUSL__', CGO_LDFLAGS=target_flags + ' -fuse-ld=lld')
        tags = 'with_gvisor,with_quic,with_utls,with_clash_api,with_tailscale,with_wireguard,with_dhcp,with_acme,with_openvpn'
        if variant == 'ref1nd':
            tags += ',ref1nd'
        output = args.output_dir.resolve() / filename
        overlay = runtime_overlay(go, source, env)
        run([go, 'build', f'-overlay={overlay}', '-buildmode=c-archive', '-tags', tags,
             '-ldflags', f'-checklinkname=0 -extar={archiver} -X github.com/sagernet/sing-box/constant.Version={version}',
             '-o', output, './ohosbridge'], source, env)
        members = subprocess.check_output([archiver, 't', output], text=True)
        if 'go.o' not in members or output.stat().st_size < 1024*1024:
            raise RuntimeError(f'Invalid kernel archive: {output}')
        print(f'Built {output} ({output.stat().st_size} bytes)', flush=True)


if __name__ == '__main__':
    main()
