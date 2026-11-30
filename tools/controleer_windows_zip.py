#!/usr/bin/env python3
"""Reject entries incompatible with ordinary Windows ZIP extraction."""
import re
import stat
import sys
import zipfile

def controleer(pad):
    gezien = {}
    with zipfile.ZipFile(pad) as z:
        if z.testzip() is not None:
            raise ValueError("ZIP CRC-fout")
        for item in z.infolist():
            naam = item.filename.rstrip("/")
            onderdelen = naam.split("/")
            if not naam or "\\" in naam or any(
                not p or p in (".", "..") or p.endswith((" ", "."))
                or re.search(r'[<>:"|?*\x00-\x1f]', p)
                or re.fullmatch(r'(CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])', p.split(".")[0], re.I)
                or len(p.encode("utf-16-le")) // 2 > 255
                for p in onderdelen
            ):
                raise ValueError(f"Ongeldig Windows-pad: {naam!r}")
            if stat.S_ISLNK(item.external_attr >> 16):
                raise ValueError(f"Symbolische koppeling: {naam}")
            # Reserveer ruimte voor een korte lokale uitpakmap (bijv. C:\\MES).
            if len(naam.encode("utf-16-le")) // 2 > 240:
                raise ValueError(f"Te lang relatief Windows-pad: {naam}")
            sleutel = naam.casefold()
            if sleutel in gezien:
                raise ValueError(f"Dubbel Windows-pad: {naam}")
            gezien[sleutel] = item.is_dir()
        for naam in gezien:
            delen = naam.split("/")
            for i in range(1, len(delen)):
                ouder = "/".join(delen[:i])
                if ouder in gezien and not gezien[ouder]:
                    raise ValueError(f"Bestand als bovenliggende map: {naam}")
    print(f"Windows ZIP-controle: {len(gezien)} paden, geen symlinks of ongeldige namen")

if __name__ == "__main__":
    controleer(sys.argv[1])
