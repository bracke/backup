FROM docker.io/library/ubuntu:24.04
COPY bin/backup /usr/local/bin/backup
COPY share/backup/messages.catalog /usr/local/share/backup/messages.catalog
WORKDIR /usr/local
USER 1000:1000
ENTRYPOINT ["/usr/local/bin/backup"]
CMD ["--sync-tree", "--native", "/session/session", "--remote", "protondrive://my-files/Documents", "/sync/data", "/sync/state", "--two-way", "--queue-offline", "--watch", "300"]
