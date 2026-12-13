FROM alpine:3.25 AS builder

# Set the working directory
WORKDIR /build

# Get the config file
COPY appconfig.yaml /conf.yml

# Get the download URL and download the binary
RUN apk add --no-cache yq && \
  export VERSION=$(yq e '.version' /conf.yml | sed 's/v//g') && \
  case $(uname -m) in \
  x86_64) \
  echo https://github.com/Radarr/Radarr/releases/download/v$VERSION/Radarr.master.$VERSION.linux-musl-core-x64.tar.gz > /tmp/download_url \
  ;; \
  aarch64) \
  echo https://github.com/Radarr/Radarr/releases/download/v$VERSION/Radarr.master.$VERSION.linux-musl-core-arm64.tar.gz > /tmp/download_url \
  ;; \
  *) \
  echo "Unsupported architecture : $(uname -m)" \
  exit 1 \
  ;; \
  esac

# Download and extract the binary
RUN echo "Download URL: $(cat /tmp/download_url)" && \
  wget -O /tmp/binary.tar.gz $(cat /tmp/download_url) && \
  tar -xvzf /tmp/binary.tar.gz -C /build --strip-components=1 && \
  rm -rf /build/Radarr.Update

# OpenTelemetry .NET auto-instrumentation, checked against the release's checksums
RUN export OTEL_VERSION=$(yq e '.otel.version' /conf.yml) && \
  case $(uname -m) in x86_64) ARCH=x64 ;; aarch64) ARCH=arm64 ;; esac && \
  ZIP=opentelemetry-dotnet-instrumentation-linux-musl-$ARCH.zip && \
  URL=https://github.com/open-telemetry/opentelemetry-dotnet-instrumentation/releases/download/$OTEL_VERSION && \
  cd /tmp && wget -O $ZIP $URL/$ZIP && wget -O checksums.txt $URL/checksums.txt && \
  grep " $ZIP\$" checksums.txt > zip.sha256 && sha256sum -c zip.sha256 && \
  mkdir /otel && unzip -q $ZIP -d /otel && \
  ln -s linux-musl-$ARCH /otel/native

FROM alpine:3.25

LABEL org.opencontainers.image.description="This is a docker image for Radarr, that work with Kubernetes security baselines."
LABEL org.opencontainers.image.licenses="WTFPL"
LABEL org.opencontainers.image.source="https://github.com/justereseau/Servarr"
LABEL maintainer="JusteSonic"

COPY --from=builder /build /app
COPY --from=builder /otel /otel
ENV OTEL_DOTNET_AUTO_HOME=/otel \
  CORECLR_PROFILER={918728DD-259F-4A6A-AC2B-B85E1B658318} \
  CORECLR_PROFILER_PATH=/otel/native/OpenTelemetry.AutoInstrumentation.Native.so

# Install runtime dependencies
RUN apk add --no-cache libintl sqlite-libs icu-libs && rm -rf /var/cache/apk/*

# Ensure the Servarr user and group exists and set the permissions
RUN adduser -D -u 1000 -h /config servarr \
  && mkdir -p /config \
  && chown -R servarr:servarr /config \
  && chown -R servarr:servarr /app

COPY --chown=0:1000 --chmod=755 ./scripts /scripts

# Set the user
USER servarr

# Expose the port
EXPOSE 8989

# Set the command
CMD ["/app/Radarr", "-nobrowser", "-data=/config"]
