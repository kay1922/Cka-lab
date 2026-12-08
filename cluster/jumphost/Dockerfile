# Exam-like terminal host: Ubuntu, kubectl with `k` alias + completion, helm, jq, yq, tmux, vim/nano,
# ssh to the nodes as an unprivileged user (then `sudo -i`), like the real CKA.
FROM ubuntu:24.04
ARG KUBECTL_VERSION
ARG HELM_VERSION
ARG YQ_VERSION
ARG UID=1000
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      bash-completion ca-certificates curl wget openssh-client vim nano tmux jq less sudo \
      iputils-ping dnsutils netcat-openbsd openssl man-db locales \
    && rm -rf /var/lib/apt/lists/* \
    && locale-gen en_US.UTF-8 C.UTF-8 >/dev/null
RUN curl -fsSLo /usr/local/bin/kubectl https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl \
    && chmod +x /usr/local/bin/kubectl \
    && curl -fsSL https://get.helm.sh/helm-${HELM_VERSION}-linux-amd64.tar.gz | tar xz -C /usr/local/bin --strip-components=1 linux-amd64/helm \
    && curl -fsSLo /usr/local/bin/yq https://github.com/mikefarah/yq/releases/download/${YQ_VERSION}/yq_linux_amd64 \
    && chmod +x /usr/local/bin/yq \
    && mkdir -p /etc/bash_completion.d && kubectl completion bash > /etc/bash_completion.d/kubectl \
    && helm completion bash > /etc/bash_completion.d/helm
# ubuntu:24.04 ships user "ubuntu" with uid 1000 — replace it with candidate
RUN (userdel -r ubuntu 2>/dev/null || true) \
    && useradd -m -s /bin/bash -u ${UID} candidate \
    && echo 'candidate ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/candidate
COPY bashrc /home/candidate/.bashrc.exam
COPY ssh_config /home/candidate/.ssh/config
RUN cat /home/candidate/.bashrc.exam >> /home/candidate/.bashrc && rm /home/candidate/.bashrc.exam \
    && chmod 700 /home/candidate/.ssh && chmod 600 /home/candidate/.ssh/config \
    && chown -R candidate:candidate /home/candidate
ENV LANG=C.UTF-8
USER candidate
WORKDIR /home/candidate
CMD ["sleep", "infinity"]
