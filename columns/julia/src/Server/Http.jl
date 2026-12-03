# Server.Http: HTTP.jl, as far as this program uses it.
#
# What is here is binding: a route table, a request read as text and an
# answer written as text. What a request means and what an answer says are
# decided, and encoded, in PureScript. The failures the binding answers
# itself (no such route, wrong method, a body too large, an exception in a
# handler) are JSON of the shape {success: false, error}, as the Python
# column's are, in the same words (Werkzeug's, for the 404 and the 405).

import HTTP

mutable struct App
    name::Base.String
    max_body::Base.Int
    routes::Base.Dict{Base.Tuple{Base.String, Base.String}, Any}
end

struct Answer
    status::Base.Int
    text::Base.String
end

struct Req
    query::Base.Dict{Base.String, Base.String}
    body::Base.String
end

createAppImpl(name, max_body) = () -> App(name, max_body, Base.Dict{Base.Tuple{Base.String, Base.String}, Any}())

getImpl(app, path, handler) = () -> (app.routes[("GET", path)] = handler; nothing)
postImpl(app, path, handler) = () -> (app.routes[("POST", path)] = handler; nothing)

respondImpl(status, text) = Answer(Base.Int(status), text)

queryParamImpl(nothing_, just, req, key) = Base.haskey(req.query, key) ? just(req.query[key]) : nothing_

body(req) = req.body

# The binding's own words, as JSON.
function _quote(s)
    io = Base.IOBuffer()
    Base.print(io, '"')
    for c in s
        if c == '"' || c == '\\'
            Base.print(io, '\\', c)
        elseif c < ' '
            Base.print(io, "\\u", Base.string(Base.UInt32(c); base = 16, pad = 4))
        else
            Base.print(io, c)
        end
    end
    Base.print(io, '"')
    Base.String(Base.take!(io))
end

_failure(status, why) = HTTP.Response(status, ["Content-Type" => "application/json"],
                                      "{\"success\":false,\"error\":" * _quote(why) * "}")

function _handle(app, req)
    uri = HTTP.URI(req.target)
    path = Base.String(uri.path)
    method = Base.String(req.method)
    handler = Base.get(app.routes, (method, path), nothing)
    if handler === nothing
        other = Base.any(k -> k[2] == path, Base.keys(app.routes))
        return other ? _failure(405, "The method is not allowed for the requested URL.") :
                       _failure(404, "The requested URL was not found on the server. If you entered the URL manually please check your spelling and try again.")
    end
    Base.length(req.body) > app.max_body &&
        return _failure(413, "the request body is longer than $(app.max_body) bytes")
    raw = Base.String(Base.copy(req.body))
    text = Base.isvalid(raw) ? raw : ""
    query = Base.Dict{Base.String, Base.String}(HTTP.queryparams(uri))
    try
        answer = handler(Req(query, text))()
        HTTP.Response(answer.status, ["Content-Type" => "application/json"], answer.text)
    catch err
        Base.showerror(Base.stderr, err, Base.catch_backtrace())
        Base.println(Base.stderr)
        _failure(500, "the server failed to answer")
    end
end

# Blocks. Each connection is a task on this one thread, so requests do not
# run at the same time; a solve shares nothing with another anyway
# (Grid.PowerModels).
serveImpl(app, host, port) = () -> begin
    Base.println("Serving on http://$host:$port")
    Base.flush(Base.stdout)
    try
        HTTP.serve(req -> _handle(app, req), host, port; verbose = false)
    catch err
        err isa Base.InterruptException || Base.rethrow()
        Base.println("interrupted: stopping")
        Base.exit(0)
    end
    nothing
end

stopOnSignal = () -> (Base.exit_on_sigint(false); nothing)
