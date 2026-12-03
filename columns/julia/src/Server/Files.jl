# Server.Files: a whole file as UTF-8 text.

readTextFileImpl(path) = Base.read(path, Base.String)
