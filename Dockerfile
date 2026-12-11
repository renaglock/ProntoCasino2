FROM python:3.12-slim
WORKDIR /srv
COPY backend/requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt && useradd --create-home --uid 10001 pronto && install -d -o pronto -g pronto /data
COPY backend/app app
COPY deploy/bootstrap_remote.py .
USER pronto
ENV PYTHONUNBUFFERED=1 PRONTO_DB=/data/pronto.sqlite3
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]
