FROM postgres:17-bookworm

# Install Patroni with etcd3 support and minimal operational tools.
RUN apt-get update \
    && apt-get install -y --no-install-recommends \
       python3 \
       python3-pip \
       python3-psycopg2 \
       python3-yaml \
       curl \
       ca-certificates \
    && pip3 install --no-cache-dir --break-system-packages "patroni[etcd3]>=3.3,<4" \
    && apt-get clean \
    && rm -rf /var/lib/apt/lists/*

RUN mkdir -p /etc/patroni /var/lib/postgresql/data /run/postgresql \
    && chown -R postgres:postgres /etc/patroni /var/lib/postgresql /run/postgresql

COPY patroni.yml.tmpl /etc/patroni/patroni.yml.tmpl
COPY post-init.sh /etc/patroni/post-init.sh
COPY entrypoint.sh /usr/local/bin/patroni-entrypoint.sh

RUN chmod 0755 /etc/patroni/post-init.sh /usr/local/bin/patroni-entrypoint.sh \
    && chown postgres:postgres /etc/patroni/patroni.yml.tmpl /etc/patroni/post-init.sh

USER postgres
EXPOSE 5432 8008

ENTRYPOINT ["/usr/local/bin/patroni-entrypoint.sh"]
