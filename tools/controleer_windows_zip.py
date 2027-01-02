#!/usr/bin/env python3
"""Reject entries incompatible with ordinary Windows ZIP extraction."""
from pathlib import Path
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
            if not naam.isascii() and not item.flag_bits & 0x800:
                raise ValueError(f"Niet-ASCII-pad zonder UTF-8 ZIP-vlag: {naam!r}")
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
            # Bevinding 1: Windows Verkenner stopt bij 260 tekens. Met hoogstens 130 in het pakket is er ruim 125 over voor
            # de map waarin iemand uitpakt, ook als Verkenner daar nog een map met de naam van de zip bij maakt.
            if len(naam.encode("utf-16-le")) // 2 > 130:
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

def maak(mapnaam, uitvoer):
    root = Path(mapnaam).absolute()
    # Python zipfile sets the UTF-8 flag for every non-ASCII filename.
    # No Info-ZIP Unicode extra fields or platform-dependent filename encoding.
    with zipfile.ZipFile(uitvoer, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for p in [root, *sorted(root.rglob("*"))]:
            if p.is_symlink() or not (p.is_dir() or p.is_file()):
                raise ValueError(f"Onverwacht bestandstype: {p}")
            naam = p.relative_to(root.parent).as_posix()
            z.write(p, naam)
            if not naam.isascii():
                print(f"UTF-8 ZIP-pad: {naam!r}")
    controleer(uitvoer)

if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "--maak":
        maak(sys.argv[2], sys.argv[3])
    else:
        controleer(sys.argv[1])
