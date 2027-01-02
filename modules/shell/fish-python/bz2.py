# python3Minimal has no _bz2 extension; read compressed man pages through bzip2(1).
import subprocess


class BZ2File:
    def __init__(self, path, mode="rb"):
        self._path = path

    def read(self):
        return subprocess.check_output(["bzip2", "-dc", str(self._path)])

    def close(self):
        pass

    def __enter__(self):
        return self

    def __exit__(self, *args):
        self.close()
