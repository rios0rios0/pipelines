FROM golang:1.27.5@sha256:3e9fdd830830e9c6005d172aefd8a14aa1fd193c9975c6cb244b7810173f6d1a

RUN apt-get update && apt-get install --yes --no-install-recommends unzip \
	&& apt-get clean autoclean \
	&& apt-get autoremove --yes \
	&& rm -rf /var/lib/apt/lists/* \
	&& rm -rf /var/lib/{apt,dpkg,cache,log}

ARG TARGETARCH

RUN AWS_ARCH=$([ "$TARGETARCH" = "arm64" ] && echo "aarch64" || echo "x86_64") \
	&& curl -fsSL --output /tmp/awscli.zip --proto '=https' --proto-redir '=https' "https://awscli.amazonaws.com/awscli-exe-linux-${AWS_ARCH}.zip" \
	&& unzip /tmp/awscli.zip -d /tmp && /tmp/aws/install \
	&& rm -rf /tmp/awscli.zip /tmp/aws && aws --version \
	&& SAM_ARCH=$([ "$TARGETARCH" = "arm64" ] && echo "arm64" || echo "x86_64") \
	&& curl -fsSL --output /tmp/aws-sam.zip --proto '=https' --proto-redir '=https' "https://github.com/aws/aws-sam-cli/releases/latest/download/aws-sam-cli-linux-${SAM_ARCH}.zip" \
	&& unzip /tmp/aws-sam.zip -d /tmp/aws-sam-installation && /tmp/aws-sam-installation/install \
	&& rm -rf /tmp/aws-sam.zip /tmp/aws-sam-installation && sam --version
