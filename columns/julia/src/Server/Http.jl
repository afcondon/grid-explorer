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
    # HTTP.jl's file server over the pages, if this process serves them.
    pages::Any
end

struct Answer
    status::Base.Int
    text::Base.String
end

struct Req
    query::Base.Dict{Base.String, Base.String}
    body::Base.String
end

createAppImpl(name, max_body) = () -> App(name, max_body, Base.Dict{Base.Tuple{Base.String, Base.String}, Any}(), Base.nothing)

getImpl(app, path, handler) = () -> (app.routes[("GET", path)] = handler; nothing)
postImpl(app, path, handler) = () -> (app.routes[("POST", path)] = handler; nothing)

# HTTP.jl's own file server: index.html for a directory, a directory without
# its slash redirected to it, byte ranges (206, 416), HEAD, and nothing
# outside the directory.
serveDirectoryImpl(app, directory) = () -> begin
    app.pages = HTTP.fileserver(directory; cache_control = "no-cache")
    nothing
end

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

const _not_found = "The requested URL was not found on the server. If you entered the URL manually please check your spelling and try again."

function _handle(app, req)
    uri = HTTP.URI(req.target)
    path = Base.String(uri.path)
    method = Base.String(req.method)
    handler = Base.get(app.routes, (method, path), nothing)
    if handler === nothing
        other = Base.any(k -> k[2] == path, Base.keys(app.routes))
        other && return _failure(405, "The method is not allowed for the requested URL.")
        # With pages, every other path is a file's, by GET and HEAD only (as
        # on Python, where the files' route takes every path).
        app.pages === nothing && return _failure(404, _not_found)
        (method == "GET" || method == "HEAD") || return _failure(405, "The method is not allowed for the requested URL.")
        answer = app.pages(req)
        answer.status == 404 && return _failure(404, _not_found)
        # HTTP.jl's table of types has no video: the landing page's loop
        # would go as application/octet-stream.
        Base.endswith(path, ".mp4") && HTTP.setheader(answer, "Content-Type" => "video/mp4")
        return answer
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
    HTTP.serve(req -> _handle(app, req), host, port; verbose = false)
    nothing
end

# Julia's own handling stands: SIGINT and SIGTERM end the process at once
# (exit codes 130 and 143, not 0). Measured, and said in the README; there
# is nothing to drain, as on Python.
stopOnSignal = () -> nothing
