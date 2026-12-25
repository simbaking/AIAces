FROM debian:bookworm-slim

ENV DEBIAN_FRONTEND=noninteractive
WORKDIR /app

RUN apt-get update && apt-get install -y --no-install-recommends \
    sbcl \
    curl \
    ca-certificates \
    libssl3 \
    libssl-dev \
    && rm -rf /var/lib/apt/lists/*

RUN curl -fsSL https://beta.quicklisp.org/quicklisp.lisp -o /tmp/quicklisp.lisp \
    && sbcl --non-interactive \
        --load /tmp/quicklisp.lisp \
        --eval '(quicklisp-quickstart:install :path "/root/quicklisp")' \
    && rm -f /tmp/quicklisp.lisp

RUN sbcl --non-interactive \
    --load /root/quicklisp/setup.lisp \
    --eval '(ql:quickload (list :hunchentoot :cl-json :alexandria :bordeaux-threads))'

COPY server.lisp run.lisp ./
COPY public ./public

RUN sbcl --non-interactive \
    --load /root/quicklisp/setup.lisp \
    --eval '(load "server.lisp")'

ENV PORT=10000
EXPOSE 10000

CMD ["sbcl", "--dynamic-space-size", "384", "--noinform", "--disable-debugger", "--load", "run.lisp"]
