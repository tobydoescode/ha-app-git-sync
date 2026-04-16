ARG BUILD_FROM
FROM ${BUILD_FROM}

# Enable community repo for sops/age, then install deps
RUN apk add --no-cache --repository=https://dl-cdn.alpinelinux.org/alpine/v3.23/community \
    jq \
    curl \
    git \
    openssh-client \
    socat \
    sops \
    age

COPY src/run.sh src/reload_map.sh src/git.sh src/ha_api.sh src/webhook.sh /

RUN chmod +x /run.sh /reload_map.sh /git.sh /ha_api.sh /webhook.sh

CMD [ "/run.sh" ]
