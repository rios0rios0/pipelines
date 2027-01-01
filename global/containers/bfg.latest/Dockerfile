FROM eclipse-temurin:8-jre@sha256:cba57bb506447fab0e462a01b9ef71b511a0c5cd182c5b05834702daa23cebff

# Note: https://rtyley.github.io/bfg-repo-cleaner/
ENV BFG_VERSION 1.14.0
ENV WORK_DIR /code

VOLUME ["${WORK_DIR}"]

# `--proto '=https' --proto-redir '=https'` rather than plain `wget`: Maven Central answers
# this artifact URL directly, and pinning both the initial protocol and any redirect to HTTPS
# keeps a redirect from ever downgrading the jar this image runs as code to plain HTTP.
RUN curl -fsSL --proto '=https' --proto-redir '=https' --output /bfg.jar "https://repo1.maven.org/maven2/com/madgag/bfg/${BFG_VERSION}/bfg-${BFG_VERSION}.jar" \
    && echo "#!/usr/bin/env sh" > /usr/bin/bfg \
    && echo "set -e" >> /usr/bin/bfg \
    && echo "if [ \"\$1\" = \"bash\" ]; then" >> /usr/bin/bfg \
    && echo "exec \$@" >> /usr/bin/bfg \
    && echo "fi" >> /usr/bin/bfg \
    && echo "java -jar /bfg.jar \$@" >> /usr/bin/bfg \
    && chmod +x /usr/bin/bfg

WORKDIR ${WORK_DIR}

ENTRYPOINT ["/usr/bin/bfg"]
