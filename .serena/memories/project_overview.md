# Progetto apri_disegno - v1.5 (web) / v1.3 (CLI)

## Scopo
Ricerca e apertura rapida di disegni PDF su rete aziendale, con tre fonti:
- **Primaria**: `srv01/DB_DISEGNI` (scansione diretta cartelle + cache)
- **Secondaria**: `srv03/elaborati_tecnici` (ricerca su file cache `.pdf_cache.txt`)
- **Terziaria, solo web e su richiesta**: `srv03/Elaborati_Tecnici_OLD`, 558.000 PDF,
  interruttore spento di default → `mem:archivio_storico_old`

Due applicazioni indipendenti che condividono la stessa logica di ricerca:
1. **CLI** — `apri_disegno.py` (zero dipendenze, cross-platform)
2. **Web** — `apri_disegno_web/` (Flask + htmx, deploy Docker)

## Logica di ricerca (identica in CLI e web)
1. Cartelle valide = directory che matchano regex `^[a-zA-Z]\d{3}`, escluse quelle con `OLD`, che contengono una sottocartella `PDF`
2. Ricerca substring case-insensitive sullo `stem` dei PDF (glob `*.pdf` + `*.PDF`)
3. Solo se DB_DISEGNI restituisce 0 risultati → ricerca in `elaborati_tecnici` leggendo `.pdf_cache.txt`
4. Risultati ordinati per nome, con origine differenziata (verde = DB_DISEGNI, giallo = elaborati_tecnici)

## Indice (entrambe le applicazioni, dal 2026-08-06)
Nessuna delle due fa piu' accessi di rete ad ogni ricerca: costruiscono un **indice completo dei PDF
in memoria** e cercano li'. Misurato: CLI 1,3-1,6 s -> ~1 ms, web 0,7-1,1 s -> ~3 ms.

- **CLI**: TTL 15 minuti, refresh in background; indice persistito in `.pdf_index.json` cosi' la
  riapertura della finestra e' istantanea. Se una ricerca non trova nulla l'indice viene ricostruito
  e la ricerca ripetuta una volta: **serve a non nascondere i disegni appena pubblicati**, ed e' il
  motivo per cui il TTL e' corto. Non allungarlo senza tenere conto di questo.
- **Web**: TTL 8 ore, refresh in background, indice su disco + `gunicorn --preload` (vedi [[web_app]])
- `elaborati_tecnici`: cache testuale `.pdf_cache.txt` generata lato server srv03 da
  `update_pdf_cache.sh` (richiede `fd`; esclude snapshot, `@eaDir`, `#recycle`; solo PDF
  modificati nell'ultimo anno). Ora letta una volta e tenuta in memoria, non ad ogni ricerca.
  Dal 2026-08-06 lo stesso script genera anche la cache dell'archivio storico ed e' stato
  riscritto a passata singola con scrittura atomica → `mem:cache_pdf_srv03`.

## Percorsi
- Linux: `/mnt/srv01/DB_DISEGNI`, `/mnt/srv03/elaborati_tecnici` (mount CIFS)
- Windows (solo CLI): `\\srv01\DB_DISEGNI`
- Credenziali Samba: `/etc/samba/credenziali` (chmod 600)

## Struttura
```
apri_disegno/
├── apri_disegno.py          # CLI principale
├── apri_disegno.py.bak      # Backup
├── install.sh               # Installazione automatica Linux Mint
├── git.clone.sh             # Clone repository
├── update_pdf_cache.sh      # Script cache lato srv03
├── etc/                     # fstab.add.txt + samba/credenziali
├── apri_disegno_web/        # App Flask (vedi memoria web_app)
└── .pdf_index.json          # Indice PDF locale, auto-generato, escluso da git
```

## Installazione client (Linux Mint)
- Repo: https://github.com/rylos/apri_disegno.git → `/home/prod/apri_disegno/`
- `sudo ./install.sh` configura: mount CIFS, 3 icone desktop (Apri Disegno, MES Qualitas, Elaborati Tecnici), avvio automatico, wrapper di riavvio (100 ms), timer systemd per il git pull giornaliero
- App persistente: terminale 195x59 in alto a sinistra, non chiudibile

## Match per nome file vs per cartella
Su elaborati_tecnici l'indice contiene il percorso relativo, quindi una ricerca prende anche i file
contenuti in una cartella (commessa) il cui nome corrisponde. Le due interfacce si comportano
**diversamente di proposito**:
- **CLI**: li scarta, mostra solo i disegni il cui nome corrisponde (elenchi altrimenti ingestibili)
- **Web**: li mostra in fondo, attenuati, con conteggio separato dai disegni veri

## Client
Quattro postazioni Linux Mint eseguono la CLI: inventario, catena di avvio e aggiornamenti in
[[client_linux_mint]].

## Novità v1.5 (solo web, 2026-12-04)
Tema light/dark di Fusion Portal (token `--fx-*`, font Inter) al posto di Tokyo Night, allineato
a vista-produzione; ricerca e riga del conteggio sticky in alto. Dettagli in `mem:web_app`.

## Novità v1.4 (solo web)
Ricerca opzionale nell'archivio storico `Elaborati_Tecnici_OLD` (interruttore per utente, spento
di default, terzo livello della cascata, tetto di 500 risultati) e riscrittura dello script di
cache su srv03.

## Novità v1.3
Indice in memoria su CLI e web; conteggio dei disegni distinto dai file trovati per nome cartella;
aggiornamento automatico dei client riparato (timer systemd al posto di un anacron che non era
mai stato funzionante).

## Novità v1.2
Loop sui risultati di `elaborati_tecnici`: dopo l'apertura di un file si torna alla lista, con opzione **R** per una nuova ricerca.
