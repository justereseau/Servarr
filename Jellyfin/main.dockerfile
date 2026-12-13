FROM debian:trixie-slim AS builder

ARG TARGETARCH

# Set the working directory
WORKDIR /build

# Get the config file
COPY appconfig.yaml /conf.yml

RUN apt-get update && \
  apt-get install -y --no-install-recommends ca-certificates curl gnupg unzip xz-utils

# Server and web from the official tarball, checked against the SHA256 that
# repo.jellyfin.org serves for it (downloads redirect to mirrors)
RUN VERSION=$(sed -n 's/^version: *v\{0,1\}//p' /conf.yml) && \
  case "$TARGETARCH" in \
  amd64|arm64) ;; \
  *) echo "Unsupported architecture : $TARGETARCH" && exit 1 ;; \
  esac && \
  FILE=jellyfin_${VERSION}-${TARGETARCH}.tar.xz && \
  URL=https://repo.jellyfin.org/files/server/linux/stable/v$VERSION/$TARGETARCH/$FILE && \
  echo "Download URL: $URL" && \
  cd /tmp && curl -fsSL -o jellyfin.sha256 "$URL?sha256" && curl -fL -o $FILE "$URL" && \
  sha256sum -c jellyfin.sha256 && \
  tar -xJf $FILE -C /build

# OpenTelemetry .NET auto-instrumentation, checked against the release's checksums
RUN OTEL_VERSION=$(sed -n '/^otel:/,$ s/^ *version: *//p' /conf.yml) && \
  case "$TARGETARCH" in amd64) ARCH=x64 ;; arm64) ARCH=arm64 ;; esac && \
  ZIP=opentelemetry-dotnet-instrumentation-linux-glibc-$ARCH.zip && \
  URL=https://github.com/open-telemetry/opentelemetry-dotnet-instrumentation/releases/download/$OTEL_VERSION && \
  cd /tmp && curl -fL -o $ZIP $URL/$ZIP && curl -fL -o checksums.txt $URL/checksums.txt && \
  grep " $ZIP\$" checksums.txt > zip.sha256 && sha256sum -c zip.sha256 && \
  mkdir /otel && unzip -q $ZIP -d /otel && \
  find /otel -name '*.debug' -delete && \
  ln -s linux-$ARCH /otel/native

# Key of the Jellyfin apt repository, for jellyfin-ffmpeg
RUN curl -fsSL https://repo.jellyfin.org/jellyfin_team.gpg.key | gpg --dearmor -o /build/jellyfin.gpg

FROM debian:trixie-slim

ARG TARGETARCH

LABEL org.opencontainers.image.description="This is a docker image for Jellyfin, that work with Kubernetes security baselines."
LABEL org.opencontainers.image.licenses="WTFPL"
LABEL org.opencontainers.image.source="https://github.com/justereseau/Servarr"
LABEL maintainer="JusteSonic"

# Same paths as the official image (jellyfin/jellyfin-packaging)
ENV LC_ALL="en_US.UTF-8" \
  LANG="en_US.UTF-8" \
  LANGUAGE="en_US:en" \
  JELLYFIN_DATA_DIR="/config" \
  JELLYFIN_CACHE_DIR="/cache" \
  JELLYFIN_CONFIG_DIR="/config/config" \
  JELLYFIN_LOG_DIR="/config/log" \
  JELLYFIN_WEB_DIR="/jellyfin/jellyfin-web" \
  JELLYFIN_FFMPEG="/usr/lib/jellyfin-ffmpeg/ffmpeg" \
  XDG_CACHE_HOME="/cache" \
  MALLOC_TRIM_THRESHOLD_=131072

COPY --from=builder /build/jellyfin.gpg /etc/apt/keyrings/jellyfin.gpg

# Runtime dependencies, jellyfin-ffmpeg and the official image's CJK fonts (subtitle burn-in)
RUN apt-get update && \
  apt-get install -y --no-install-recommends ca-certificates && \
  printf 'Types: deb\nURIs: https://repo.jellyfin.org/debian\nSuites: trixie\nComponents: main\nArchitectures: %s\nSigned-By: /etc/apt/keyrings/jellyfin.gpg\n' "$TARGETARCH" \
  > /etc/apt/sources.list.d/jellyfin.sources && \
  apt-get update && \
  apt-get install -y --no-install-recommends \
  jellyfin-ffmpeg7 openssl locales libicu76 libfontconfig1 libfreetype6 libjemalloc2 \
  fonts-wqy-zenhei fonts-wqy-microhei fonts-arphic-ukai fonts-arphic-uming fonts-noto-cjk \
  fonts-ipafont-mincho fonts-ipafont-gothic fonts-unfonts-core && \
  sed -i -e 's/# en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen && locale-gen && \
  mkdir -p /usr/lib/jellyfin && \
  ln -s /usr/lib/$(uname -m)-linux-gnu/libjemalloc.so.2 /usr/lib/jellyfin/libjemalloc.so.2 && \
  rm -rf /var/lib/apt/lists/*

ENV LD_PRELOAD=/usr/lib/jellyfin/libjemalloc.so.2

COPY --from=builder /build/jellyfin /jellyfin
COPY --from=builder /otel /otel
ENV OTEL_DOTNET_AUTO_HOME=/otel \
  CORECLR_PROFILER={918728DD-259F-4A6A-AC2B-B85E1B658318} \
  CORECLR_PROFILER_PATH=/otel/native/OpenTelemetry.AutoInstrumentation.Native.so

# Ensure the Jellyfin user and group exists and set the permissions
RUN useradd -u 1000 -U -d /config -s /usr/sbin/nologin jellyfin \
  && mkdir -p /config /cache \
  && chown jellyfin:jellyfin /config /cache \
  && test -e /usr/lib/jellyfin/libjemalloc.so.2

# Set the user
USER jellyfin

# Expose the port
EXPOSE 8096

# Set the command
ENTRYPOINT ["/jellyfin/jellyfin"]
