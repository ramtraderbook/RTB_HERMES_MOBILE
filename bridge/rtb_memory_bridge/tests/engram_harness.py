import os
import secrets
import shutil
import socket
import subprocess
import tempfile
import time
import urllib.request
from pathlib import Path


class EngramHarness:
    def __enter__(self):
        self.directory = tempfile.mkdtemp()
        historical = Path(os.environ['USERPROFILE'], '.engram').resolve()
        assert not Path(self.directory).resolve().is_relative_to(historical)
        with socket.socket() as sock:
            sock.bind(('127.0.0.1', 0))
            self.port = sock.getsockname()[1]
        assert self.port != 7437
        self.url = f'http://127.0.0.1:{self.port}'
        self.token = secrets.token_hex(32)
        env = os.environ.copy()
        env.update(ENGRAM_DATA_DIR=self.directory, ENGRAM_PORT=str(self.port), ENGRAM_HTTP_TOKEN=self.token)
        binary = Path(os.environ['LOCALAPPDATA']) / 'engram' / 'bin' / 'engram'
        try:
            self.process = subprocess.Popen([str(binary), 'serve', str(self.port)], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            for _ in range(100):
                if self.process.poll() is not None:
                    raise RuntimeError('Engram exited during startup')
                try:
                    with urllib.request.urlopen(self.url + '/health', timeout=0.2):
                        return self
                except (OSError, TimeoutError):
                    time.sleep(0.1)
            raise RuntimeError('Engram startup timed out')
        except BaseException:
            self.__exit__(None, None, None)
            raise

    def __exit__(self, *args):
        if hasattr(self, 'process'):
            self.process.terminate()
            try:
                self.process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
        shutil.rmtree(self.directory)
