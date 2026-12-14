# All three apps share one SDK, generated translations and web assets.
FROM ghcr.io/cirruslabs/flutter:stable AS sdk
ARG FRONTEND_UID=1000
ARG FRONTEND_GID=1000
WORKDIR /app
RUN mkdir -p /home/frontend /app /notechondria_shared \
    && chown -R ${FRONTEND_UID}:${FRONTEND_GID} /home/frontend /app /notechondria_shared /sdks/flutter
USER ${FRONTEND_UID}:${FRONTEND_GID}
ENV HOME=/home/frontend
RUN git config --global --add safe.directory /sdks/flutter \
    && flutter config --enable-web

WORKDIR /notechondria_shared
COPY --chown=${FRONTEND_UID}:${FRONTEND_GID} notechondria_shared/pubspec.* ./
RUN flutter pub get --enforce-lockfile
COPY --chown=${FRONTEND_UID}:${FRONTEND_GID} notechondria_shared/ .
RUN flutter gen-l10n

FROM sdk AS shared_test
RUN flutter analyze --no-pub --no-fatal-infos && flutter test --no-pub --concurrency=1 --reporter expanded

FROM sdk AS frontend_base
ARG APP
WORKDIR /app
COPY --chown=${FRONTEND_UID}:${FRONTEND_GID} ${APP}/pubspec.* ./
RUN flutter pub get --enforce-lockfile
COPY --chown=${FRONTEND_UID}:${FRONTEND_GID} ${APP}/ .

FROM frontend_base AS frontend_test
RUN flutter analyze --no-pub --no-fatal-infos && flutter test --no-pub --concurrency=1 --reporter expanded

FROM python:3.11-slim-bookworm AS web_fonts
RUN apt-get update && apt-get install -y --no-install-recommends fonts-noto-cjk \
    && pip install --no-cache-dir fonttools==4.58.5
COPY web_fonts.py notechondria_shared/lib/l10n/app_zh.arb /tmp/
WORKDIR /tmp
RUN mkdir /fonts && python web_fonts.py

FROM frontend_base AS frontend_build
ARG FRONTEND_API_BASE_URL
ARG APP_BASE_HREF=/
ARG APP_VERSION
RUN flutter build web --release --no-pub --no-web-resources-cdn --no-tree-shake-icons \
    --base-href "$APP_BASE_HREF" ${FRONTEND_API_BASE_URL:+--dart-define="DEFAULT_API_URL=$FRONTEND_API_BASE_URL"} \
    --dart-define="APP_VERSION=${APP_VERSION:-dev}"
COPY --from=web_fonts --chown=${FRONTEND_UID}:${FRONTEND_GID} /fonts/ build/web/assets/fonts/
COPY web_fonts.py /tmp/
RUN python3 /tmp/web_fonts.py build/web/assets

FROM scratch AS web_bundle
COPY --from=frontend_build /app/build/web/ /

FROM python:3.11-slim-bookworm AS chromium

# Debian provides a native Chromium on the ARM64 Jenkins host.
RUN apt-get update && apt-get install -y --no-install-recommends chromium fonts-liberation \
    && rm -rf /var/lib/apt/lists/* \
    && pip install --no-cache-dir playwright==1.56.0
ENV HOME=/tmp
USER 1000:1000
WORKDIR /src
ENTRYPOINT ["python", "-Bu", "deployment/jenkins/scripts/probe_web.py"]

# Exercise the browser-only file APIs in an isolated build stage. No test
# hook or Chrome binaries reach the shipped web directory.
FROM chromium AS opfs_env
USER root
RUN apt-get update && apt-get install -y --no-install-recommends git unzip xz-utils \
    && printf '%s\n' '#!/bin/sh' 'exec chromium --no-sandbox --disable-dev-shm-usage --disable-background-networking "$@"' > /usr/local/bin/chrome-headless \
    && chmod +x /usr/local/bin/chrome-headless
COPY --from=sdk --chown=1000:1000 /sdks/flutter /sdks/flutter
COPY --from=sdk --chown=1000:1000 /home/frontend /home/frontend
COPY --from=sdk --chown=1000:1000 /notechondria_shared /notechondria_shared
ENV HOME=/home/frontend CHROME_EXECUTABLE=/usr/local/bin/chrome-headless
USER 1000:1000
WORKDIR /notechondria_shared

FROM opfs_env AS opfs
RUN /sdks/flutter/bin/flutter test --no-pub --platform chrome --concurrency=1 --reporter expanded \
    --dart-define=NOTECHONDRIA_TEST_OPFS_FOLDER=true test/local_folder_opfs*_test.dart

FROM nginx:1.27-alpine AS frontend_runtime
ARG APP
ENV FRONTEND_BACKEND_ORIGIN=http://nginx
RUN rm /etc/nginx/conf.d/default.conf
COPY ${APP}/nginx/default.conf.template /etc/nginx/templates/default.conf.template
COPY --from=frontend_build /app/build/web /usr/share/nginx/html
EXPOSE 80
