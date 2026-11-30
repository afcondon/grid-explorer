# Server.Files: read a text file.


def readTextFileImpl(path):
    with open(path, encoding="utf-8") as f:
        return f.read()
