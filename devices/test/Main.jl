# The harness's own FFI on Julia: file IO and argv. Library calls only.
machineNames(directory) = () -> Base.Any[f[1:end-5] for f in Base.sort(Base.readdir(directory)) if Base.endswith(f, ".json")]
readText(path) = () -> Base.read(path, Base.String)
writeText(path) = content -> () -> (Base.write(path, content); nothing)
arg(i) = () -> (i + 1 <= Base.length(Base.ARGS) ? Base.ARGS[i + 1] : "")
