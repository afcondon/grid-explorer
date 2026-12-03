# Server.Env: the process environment.

function envIntImpl(name, fallback)
    raw = Base.get(Base.ENV, name, "")
    raw == "" && return fallback
    n = Base.tryparse(Base.Int, raw)
    n === nothing && (Base.println(Base.stderr, "$name=$(Base.repr(raw)) is not an integer"); Base.exit(1))
    n
end

envStringImpl(name, fallback) = (raw = Base.get(Base.ENV, name, ""); raw == "" ? fallback : raw)
