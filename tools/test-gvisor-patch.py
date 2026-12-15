#!/usr/bin/env python3
"""Check upstream patch drift and execute the patched FD decision with real OS FDs."""
import importlib.util
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

spec = importlib.util.spec_from_file_location('kernels', Path(__file__).with_name('build-kernels.py'))
kernels = importlib.util.module_from_spec(spec)
spec.loader.exec_module(kernels)


class GvisorPatchTest(unittest.TestCase):
    @unittest.skipIf(sys.platform == 'win32', 'real OS FD semantics rely on unix syscall.Fstat; run on Linux/macOS')
    def test_supported_upstream_forms_and_fd_errors(self):
        for result in ['err', 'fmt.Errorf("unix.Fstat(%v,...) failed: %v", fd, err)']:
            with self.subTest(result=result), tempfile.TemporaryDirectory() as temp:
                path = Path(temp) / 'endpoint.go'
                path.write_text('''func IsSocketFD(fd int) (bool, error) {
 var stat unix.Stat_t
 if err := unix.Fstat(fd, &stat); err != nil {
  return false, ''' + result + '''
 }
 return (stat.Mode & unix.S_IFSOCK) == unix.S_IFSOCK, nil
}
''')
                kernels.patch_gvisor_socket_detection(path)
                patched = path.read_text()
                kernels.patch_gvisor_socket_detection(path)
                self.assertEqual(path.read_text(), patched)
                program = '''package main
import ("fmt"; "os"; "syscall")
var injected error
func fstat(fd int, stat *syscall.Stat_t) error {
 if injected != nil { return injected }; return syscall.Fstat(fd, stat)
}
''' + patched.replace('unix.Fstat', 'fstat').replace('unix.', 'syscall.') + '''
func check(fd int, want bool, wantErr bool) {
 value, err := IsSocketFD(fd)
 if value != want || (err != nil) != wantErr { panic(fmt.Sprint(value, err)) }
}
func main() {
 f, err := os.CreateTemp("", "ohos-fd-test"); if err != nil { panic(err) }
 defer os.Remove(f.Name()); defer f.Close()
 check(int(f.Fd()), false, false)
 fd, err := syscall.Socket(syscall.AF_INET, syscall.SOCK_STREAM, 0); if err != nil { panic(err) }
 defer syscall.Close(fd); check(fd, true, false)
 check(-1, false, true)
 for _, e := range []error{syscall.EPERM, syscall.EACCES} { injected=e; check(int(f.Fd()), false, false) }
 injected=syscall.EBADF; check(-1, false, true)
 fmt.Println("file, socket, invalid descriptor and permission cases passed")
}
'''
                main = Path(temp) / 'main.go'
                main.write_text(program)
                subprocess.run(['go', 'run', str(main)], check=True, timeout=60)

    def test_unknown_source_fails_without_writing(self):
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / 'endpoint.go'
            original = 'func IsSocketFD(fd int) (bool, error) { return false, nil }'
            path.write_text(original)
            with self.assertRaises(RuntimeError):
                kernels.patch_gvisor_socket_detection(path)
            self.assertEqual(path.read_text(), original)


if __name__ == '__main__':
    unittest.main()
