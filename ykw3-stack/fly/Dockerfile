# The whole compose stack inside one Fly Machine: Docker-in-Docker, with images and databases on the volume.
# Built from the folder deploy.sh stages (repo root layout), which holds no secrets.
FROM docker:28-dind
RUN apk add --no-cache bash jq
COPY . /stack
ENTRYPOINT ["/stack/ykw3-stack/fly/entrypoint.sh"]
