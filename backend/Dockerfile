FROM python:3.12-slim
WORKDIR /app
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt
COPY . .
RUN useradd --create-home medimate && mkdir -p /data/uploads && chown -R medimate:medimate /app /data
USER medimate
ENV DATABASE_URL=sqlite:////data/medimate.db UPLOAD_DIR=/data/uploads
EXPOSE 8000
CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000"]

