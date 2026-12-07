"""Run a native executable with stdout attached to a full nonblocking pipe."""

import os
import shutil
import subprocess
import sys


def main():
    reader, writer = os.pipe()
    os.set_blocking(writer, False)
    filled = 0
    for block in (bytes(4096), bytes(1)):
        try:
            while True:
                filled += os.write(writer, block)
        except BlockingIOError:
            pass

    with subprocess.Popen(sys.argv[1:], stdout=writer) as child:
        os.close(writer)
        # Give a writer that drops the line a chance to exit before draining.
        try:
            child.wait(timeout=0.1)
        except subprocess.TimeoutExpired:
            pass
        with os.fdopen(reader, "rb") as pipe:
            pipe.read(filled)
            shutil.copyfileobj(pipe, sys.stdout.buffer)
        return child.wait()


if __name__ == "__main__":
    sys.exit(main())
