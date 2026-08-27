FROM python:3.9-slim

WORKDIR /app

# Instalar dependencias desde requirements.txt
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Copiar código fuente
COPY . .

CMD ["python", "-u", "main.py"]
