"""Servicio mínimo para abrir la puerta: pulso ON -> espera -> OFF en un apagador Tapo (control local)."""
import asyncio
import hmac
import logging
import os
import time

import httpx
from fastapi import FastAPI, Header, HTTPException
from kasa import Discover

TAPO_HOST = os.environ["TAPO_HOST"]            # IP fija del apagador
TAPO_USER = os.environ["TAPO_USER"]            # correo de la cuenta Tapo
TAPO_PASS = os.environ["TAPO_PASS"]
API_TOKEN = os.environ["API_TOKEN"]            # token largo y aleatorio
PULSE_SECONDS = float(os.getenv("PULSE_SECONDS", "1"))
MIN_INTERVAL = float(os.getenv("MIN_INTERVAL", "5"))      # seg. mínimos entre aperturas
MAX_FAILS = int(os.getenv("MAX_FAILS", "10"))             # intentos fallidos antes de bloquear
LOCKOUT_SECONDS = float(os.getenv("LOCKOUT_SECONDS", "300"))
TG_TOKEN = os.getenv("TELEGRAM_BOT_TOKEN")     # opcional
TG_CHAT = os.getenv("TELEGRAM_CHAT_ID")        # opcional

logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
log = logging.getLogger("puerta")

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
lock = asyncio.Lock()
state = {"last_open": 0.0, "fails": 0, "locked_until": 0.0}


async def notify(text: str) -> None:
    if not (TG_TOKEN and TG_CHAT):
        return
    try:
        async with httpx.AsyncClient(timeout=5) as client:
            await client.post(
                f"https://api.telegram.org/bot{TG_TOKEN}/sendMessage",
                json={"chat_id": TG_CHAT, "text": text},
            )
    except Exception as exc:  # la notificación nunca debe tumbar la apertura
        log.warning("Telegram falló: %s", exc)


def check_auth(authorization: str | None) -> None:
    now = time.monotonic()
    expected = f"Bearer {API_TOKEN}"
    valid = bool(authorization) and hmac.compare_digest(authorization.encode(), expected.encode())
    if valid:
        # Un token válido nunca se bloquea: con 256 bits el bloqueo no protege nada
        # y solo permitiría que un tercero dejara fuera al dueño.
        state["fails"] = 0
        return
    if now < state["locked_until"]:
        raise HTTPException(429, "bloqueado temporalmente")
    state["fails"] += 1
    if state["fails"] >= MAX_FAILS:
        state["locked_until"] = now + LOCKOUT_SECONDS
        state["fails"] = 0
        log.warning("Demasiados intentos fallidos: bloqueo de %ss", LOCKOUT_SECONDS)
        asyncio.create_task(notify("⚠️ Puerta: demasiados intentos con token inválido"))
    raise HTTPException(401, "no autorizado")


async def pulse() -> None:
    dev = await Discover.discover_single(TAPO_HOST, username=TAPO_USER, password=TAPO_PASS)
    try:
        await dev.update()
        await dev.turn_on()
        try:
            await asyncio.sleep(PULSE_SECONDS)
        finally:
            await dev.turn_off()  # pase lo que pase, se apaga
    finally:
        await dev.disconnect()


@app.post("/door/open")
async def open_door(authorization: str | None = Header(default=None)):
    check_auth(authorization)
    async with lock:
        now = time.monotonic()
        if now - state["last_open"] < MIN_INTERVAL:
            raise HTTPException(429, "espera unos segundos")
        try:
            await pulse()
        except Exception as exc:
            log.exception("Error al abrir")
            await notify(f"❌ Puerta: error al abrir ({type(exc).__name__})")
            raise HTTPException(502, "no se pudo contactar el apagador")
        state["last_open"] = time.monotonic()
    log.info("Puerta abierta")
    await notify("🚪 Puerta abierta desde el reloj")
    return {"ok": True}


@app.get("/health")
async def health():
    return {"ok": True}
