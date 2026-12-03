# Main's own FFI: argv, exit, writing a file. Library calls only.
argv = () -> Base.Any[a for a in Base.ARGS]
exitWith(code) = () -> Base.exit(code)
writeText(path) = content -> () -> (Base.write(path, content); nothing)
