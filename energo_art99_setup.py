#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Настройка каналов и приветствия ENERGO ART99 для TeamSpeak 3.
Не удаляет существующие каналы; повторный запуск не создаёт дубликаты.
"""
import getpass
import re
import socket
import sys

HOST, PORT, SERVER_ID = "127.0.0.1", 10011, 1
AFK_TIMEOUT_SECONDS = 300

WELCOME = """⚔ ДОБРО ПОЖАЛОВАТЬ НА СЕРВЕР ENERGO ART99! ⚔

🚜 Приветствуем тебя в рядах нашего танкового братства!

Здесь собираются настоящие бойцы World of Tanks, готовые идти к победе в любых режимах:

🏰 Укрепрайоны
🔥 Натиск
👑 Глобальная карта
🚜 Взводные бои
🎯 Совместная игра и прокачка

📜 Уважай соклановцев, слушай командование, соблюдай дисциплину и помогай своему коллективу.

🎖 Помни: один танк может изменить бой, но сплочённый клан меняет ход сражения!

⚡ ENERGO ART99 — ЭНЕРГИЯ ПОБЕДЫ!
⚔ В БОЮ НЕ ОСТАВЛЯЕМ СВОИХ!"""

STRUCTURE = [
    ("═══ [01] ШТАБ ENERGO ART99 ═══", ["📢・Приветствие", "📜・Устав и правила", "📡・Новости клана", "🎖・Командование"]),
    ("═══ [02] БОЕВОЙ ШТАБ ═══", ["🚜・Поиск взвода", "⚔・Взвод №1", "⚔・Взвод №2", "⚔・Взвод №3"]),
    ("═══ [03] УКРЕПРАЙОН ═══", ["🛡・Сбор на укрепы", "⚔・Укрепрайон №1", "⚔・Укрепрайон №2", "📋・Тактика и построения"]),
    ("═══ [04] НАТИСК ═══", ["🔥・Сбор на натиск", "⚔・Натиск | Команда 1", "⚔・Натиск | Команда 2"]),
    ("═══ [05] ГЛОБАЛЬНАЯ КАРТА ═══", ["👑・Сбор на ГК", "⚔・ГК | Основной состав", "🛡・ГК | Резерв"]),
    ("═══ [06] СВОБОДНАЯ ЗОНА ═══", ["💬・Общение", "🤝・Гостевая"]),
    ("═══ [07] СЛУЖЕБНАЯ ЗОНА ═══", ["💤・AFK | Автоматический", "🔒・Канал администрации"]),
]

def esc(v):
    return (str(v).replace("\\", "\\\\").replace("/", "\\/")
            .replace(" ", "\\s").replace("|", "\\p")
            .replace("\n", "\\n").replace("\r", "\\r").replace("\t", "\\t"))

def unesc(v):
    repl = {r"\s": " ", r"\p": "|", r"\/": "/", r"\n": "\n",
            r"\r": "\r", r"\t": "\t", r"\\": "\\"}
    return re.sub(r"\\[sp/nrt\\]", lambda m: repl.get(m.group(0), m.group(0)), v)

def rows(response):
    out = []
    for line in response.splitlines():
        if not line or line.startswith("error "):
            continue
        row = {}
        for item in line.split("|"):
            if "=" in item:
                k, v = item.split("=", 1)
                row[k] = unesc(v)
        if row:
            out.append(row)
    return out

class TSQuery:
    def __init__(self, password):
        self.sock = socket.create_connection((HOST, PORT), timeout=10)
        self.sock.settimeout(15)
        self.file = self.sock.makefile("rwb", buffering=0)
        greeting, welcome = self.file.readline(), self.file.readline()
        if not greeting.startswith(b"TS3") or not welcome:
            raise RuntimeError("Не удалось получить приветствие ServerQuery.")
        self.command("login client_login_name=serveradmin client_login_password=" + esc(password))
        self.command(f"use sid={SERVER_ID}")

    def command(self, cmd):
        self.file.write((cmd + "\n").encode("utf-8"))
        result = []
        while True:
            raw = self.file.readline()
            if not raw:
                raise RuntimeError("ServerQuery закрыл соединение.")
            line = raw.decode("utf-8", errors="replace").strip()
            if line.startswith("error "):
                m = re.search(r"\bid=(\d+)", line)
                code = int(m.group(1)) if m else -1
                if code:
                    msg = re.search(r"\bmsg=(.*)", line)
                    raise RuntimeError(f"ServerQuery error {code}: {unesc(msg.group(1)) if msg else line}")
                return "\n".join(result)
            result.append(line)

    def close(self):
        try:
            self.file.write(b"quit\n")
            self.file.close()
            self.sock.close()
        except Exception:
            pass

def main():
    print("ENERGO ART99 — создание структуры каналов и настройка приветствия")
    print("Существующие каналы не удаляются. Пароль ServerQuery не сохраняется.")
    q = None
    try:
        password = getpass.getpass("Пароль ServerQuery serveradmin: ")
        q = TSQuery(password)
        current = rows(q.command("channellist"))
        channel_ids = {r["channel_name"]: r["cid"] for r in current if "channel_name" in r and "cid" in r}
        created = reused = 0
        afk_id = None

        for category, children in STRUCTURE:
            parent = channel_ids.get(category)
            if parent:
                reused += 1
                print("[уже есть] " + category)
            else:
                result = rows(q.command("channelcreate channel_name=" + esc(category) + " channel_flag_permanent=1"))
                parent = result[0].get("cid") if result else None
                if not parent:
                    raise RuntimeError("Не удалось создать категорию: " + category)
                channel_ids[category] = parent
                created += 1
                print("[создана] " + category)

            for name in children:
                cid = channel_ids.get(name)
                if cid:
                    reused += 1
                    print("  [уже есть] " + name)
                else:
                    result = rows(q.command("channelcreate channel_name=" + esc(name) +
                                            " channel_flag_permanent=1 channel_pid=" + str(parent)))
                    cid = result[0].get("cid") if result else None
                    if not cid:
                        raise RuntimeError("Не удалось создать канал: " + name)
                    channel_ids[name] = cid
                    created += 1
                    print("  [создан] " + name)
                if name == "💤・AFK | Автоматический":
                    afk_id = cid

        edit = "serveredit virtualserver_welcomemessage=" + esc(WELCOME)
        if afk_id:
            edit += " virtualserver_afk_channel=" + str(afk_id)
            edit += " virtualserver_afk_timeout=" + str(AFK_TIMEOUT_SECONDS)
        q.command(edit)

        print("\nГотово. Создано:", created, "| Уже существовало:", reused)
        print("Приветствие сервера обновлено.")
        print("AFK-канал назначен; тайм-аут автоматического перемещения — 5 минут.")
        print("Канал администрации создан, но пока НЕ закрыт паролем и отдельными правами.")
        print("Группы и права пользователей не менялись.")
    except Exception as e:
        print("\nОШИБКА:", e)
        print("Проверь работу TeamSpeak, локальный TCP-порт 10011, пароль и права serveradmin.")
        sys.exit(1)
    finally:
        if q:
            q.close()

if __name__ == "__main__":
    main()