FROM debian:bookworm-slim

RUN apt-get update \
 && apt-get install -y --no-install-recommends curl jq unzip ca-certificates \
 && rm -rf /var/lib/apt/lists/*

COPY check-mods.sh /usr/local/bin/check-mods.sh
RUN chmod +x /usr/local/bin/check-mods.sh

ENV MC_VERSION=26.3 \
    LOADER=fabric \
    MODE=check \
    ALLOW_BETA=false \
    BACKUP_DIR=/backup

ENTRYPOINT ["/usr/local/bin/check-mods.sh"]
