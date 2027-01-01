FROM amazon/aws-cli:latest@sha256:6162148aefc9176c2c8612bd0f6380fbf2ca50b8fe8d0c787a3ff63be155e83a

RUN yum install -y unzip; yum clean all

ARG TARGETARCH

RUN SAM_ARCH=$([ "$TARGETARCH" = "arm64" ] && echo "arm64" || echo "x86_64") \
	&& curl -L --output /tmp/aws-sam.zip --proto '=https' --proto-redir '=https' "https://github.com/aws/aws-sam-cli/releases/latest/download/aws-sam-cli-linux-${SAM_ARCH}.zip" \
	&& unzip /tmp/aws-sam.zip -d /tmp/aws-sam-installation && /tmp/aws-sam-installation/install \
	&& rm -rf /tmp/aws-sam.zip /tmp/aws-sam-installation && sam --version

ENTRYPOINT ["/bin/bash", "-c"]
