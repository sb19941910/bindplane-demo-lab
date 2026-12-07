FROM python:3.12-alpine
ENV PYTHONUNBUFFERED=1
COPY gen.py /gen.py
COPY measure.py /measure.py
EXPOSE 9100
CMD ["python", "-u", "/gen.py"]
