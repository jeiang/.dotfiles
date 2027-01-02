# python3Minimal has no zlib extension; read compressed man pages through gzip(1).
import subprocess


class _Reader:
    def __init__(self, path, mode="rb"):
        self._path = path

    def read(self):
        return subprocess.check_output(["gzip", "-dc", str(self._path)])

    def close(self):
        pass

    def __enter__(self):
        return self

    def __exit__(self, *args):
        self.close()


def open(path, mode="rb"):
    return _Reader(path, mode)
