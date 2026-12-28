FROM python:3.14-alpine

# Picks up security fixes released after the base image was built.
RUN apk upgrade --no-cache

WORKDIR /app

COPY requirements.txt .
# The running app does not need pip, and pip bundles libraries that need patching.
RUN pip install --no-cache-dir -r requirements.txt && python -m pip uninstall --yes pip

# Lets the app verify the database's certificate.
ADD --chmod=444 https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem rds-ca.pem
COPY app.py .

ARG APP_VERSION=dev
ENV APP_VERSION=$APP_VERSION PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1

# Keeps /tmp writable for a non-root user on Fargate.
VOLUME /tmp

USER 10001
EXPOSE 8080
HEALTHCHECK CMD ["python", "-c", "import os, urllib.request; urllib.request.urlopen('http://127.0.0.1:' + os.environ.get('PORT', '8080') + '/healthz', timeout=3)"]
CMD ["python", "app.py"]
