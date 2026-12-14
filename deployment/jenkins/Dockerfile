FROM python:3.11-slim-bookworm AS cli
RUN pip install --no-cache-dir build==1.2.2.post1 setuptools==80.9.0 wheel==0.45.1
WORKDIR /cli
COPY cli/ .
RUN python -m build --no-isolation

FROM scratch AS packages
COPY --from=cli /cli/dist/ /

FROM python:3.11-slim-bookworm AS book
ARG TARGETARCH
RUN case "$TARGETARCH" in \
        arm64) platform=aarch64-unknown-linux-musl ;; \
        amd64) platform=x86_64-unknown-linux-gnu ;; \
        *) exit 1 ;; \
    esac && python -c "import urllib.request; urllib.request.urlretrieve('https://github.com/rust-lang/mdBook/releases/download/v0.4.40/mdbook-v0.4.40-$platform.tar.gz', '/tmp/book.tar.gz')" \
    && tar xzf /tmp/book.tar.gz -C /usr/local/bin mdbook
COPY docs/ /docs/
# mdBook maps readme.md to index.html. Keep the engineering handoff separate.
RUN mv /docs/index.md /docs/handoff.md \
    && sed -i 's|(index.md)|(handoff.md)|' /docs/SUMMARY.md \
    && mdbook build /docs

FROM scratch AS docs
COPY --from=book /docs/build/ /
