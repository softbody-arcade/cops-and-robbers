import os
import shutil
import stat
import sys


def copy_exclusive(source, destination, mode_source):
    source_fd = os.open(source, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(source_fd, "rb") as src:
        source_info = os.fstat(source_fd)
        if not stat.S_ISREG(source_info.st_mode):
            raise OSError("copy source is not a regular file")
        mode = None
        if mode_source:
            info = source_info if mode_source == source else os.stat(mode_source, follow_symlinks=False)
            if not stat.S_ISREG(info.st_mode):
                raise OSError("permission source is not a regular file")
            mode = stat.S_IMODE(info.st_mode)
        flags = os.O_CREAT | os.O_EXCL | os.O_WRONLY
        fd = os.open(destination, flags, 0o666 if mode is None else 0o600)
        try:
            with os.fdopen(fd, "wb") as dst:
                if mode is not None:
                    os.fchmod(fd, mode)
                shutil.copyfileobj(src, dst)
        except OSError as err:
            print(err, file=sys.stderr)
            sys.exit(3)


if __name__ == "__main__":
    try:
        copy_exclusive(*sys.argv[1:])
    except OSError as err:
        sys.exit(str(err))
