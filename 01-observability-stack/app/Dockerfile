FROM python:3.12-slim

LABEL org.opencontainers.image.title="cloud-ops-lab-app" \
      org.opencontainers.image.description="Demo service with Prometheus metrics for the cloud-ops-lab"

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    APP_PORT=8080

WORKDIR /app
COPY app.py .

# Run as an unprivileged user
RUN useradd --system --uid 10001 --no-create-home appuser
USER 10001

EXPOSE 8080

HEALTHCHECK --interval=15s --timeout=3s --retries=3 \
  CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8080/healthz', timeout=2).status == 200 else 1)"

CMD ["python", "app.py"]
