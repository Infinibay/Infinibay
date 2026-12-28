FROM alpine:3.21

RUN apk add --no-cache keepalived curl iproute2

COPY keepalived.conf.tmpl /etc/keepalived/keepalived.conf.tmpl
COPY check_control_plane.sh /etc/keepalived/check_control_plane.sh
COPY notify.sh /etc/keepalived/notify.sh
COPY entrypoint.sh /usr/local/bin/keepalived-entrypoint.sh

RUN chmod 0755 \
      /etc/keepalived/check_control_plane.sh \
      /etc/keepalived/notify.sh \
      /usr/local/bin/keepalived-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/keepalived-entrypoint.sh"]
