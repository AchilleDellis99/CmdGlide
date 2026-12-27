# CmdGlide

App per la barra dei menu di macOS: tieni premuto **⌘** e il trackpad diventa un telecomando.

![Mappa delle zone del trackpad](docs/trackpad.png)

| Dove | Gesto con ⌘ premuto | Azione iniziale |
|---|---|---|
| Lato destro | su / giù | Volume |
| Lato sinistro | su / giù | Luminosità dello schermo integrato |
| Bordo in alto | scorri o fai clic a destra / sinistra | Manda avanti / indietro il video |
| Bordo in alto | tocco o clic al centro | Play / Pausa |
| Bordo in basso | tocco o clic al centro | Screenshot di un'area |
| Bordo in basso | scorri o fai clic a destra / sinistra | Screenshot intero / Mission Control |
| Centro | disegna ○ | Copia un'area negli appunti |
| Centro | disegna □ | Mostra la scrivania |
| Centro | disegna Z | Blocca lo schermo |

Tutto si cambia nelle impostazioni. Puoi anche disegnare forme nuove e collegarle a un'app,
un link, un comando rapido o una combinazione di tasti.

Le forme non devono essere perfette. Se una non viene riconosciuta, apri **Forme** nelle impostazioni,
disegnala di nuovo e scegli da **Era…** quella giusta: CmdGlide impara il tuo tratto.

## Installazione

Serve macOS 14 o successivo, su Mac Apple Silicon o Intel.

1. Scarica il DMG dall'[ultima release](https://github.com/AchilleDellis99/CmdGlide/releases/latest), aprilo e trascina CmdGlide in Applicazioni.
2. Apri CmdGlide. L'app non è autenticata da Apple, quindi macOS la blocca: vai in
   Impostazioni di Sistema → Privacy e sicurezza e premi **Apri comunque**.
3. Concedi il permesso **Accessibilità** quando l'app lo chiede.

### Compilarla da sé

Serve Xcode 26 o successivo. `./scripts/make-dmg.sh` crea il DMG, questo comando solo l'app:

```bash
./scripts/build-app.sh
```

Sposta `dist/CmdGlide.app` in Applicazioni, aprila e concedi il permesso **Accessibilità**
(Impostazioni di Sistema → Privacy e sicurezza → Accessibilità).

Senza un certificato, macOS considera ogni ricompilazione un'app nuova: se i gesti smettono di
funzionare, rimuovi CmdGlide dall'elenco Accessibilità e aggiungila di nuovo. Per evitarlo, firma con
`CODESIGN_IDENTITY="Apple Development: …" ./scripts/build-app.sh`.

## Da sapere

- Avanti e indietro premono le frecce → e ← nell'app in primo piano: il video deve essere attivo.
- Le schermate usano le scorciatoie standard di macOS (⌘⇧3, ⌘⇧4, ⌘⇧5).
- Posizione delle dita e luminosità passano da framework privati di Apple (`MultitouchSupport`,
  `DisplayServices`): l'app non può stare sul Mac App Store e un aggiornamento di macOS può romperla.
- Con ⌘ premuto, i clic sui bordi in alto e in basso eseguono l'azione della zona. Per aprire un link con
  ⌘-clic usa il resto del trackpad, oppure imposta “Nessuna azione” su quel bordo.
- Se premi un altro tasto, fai clic altrove o appoggi un secondo dito, il gesto si annulla. ⌘C e simili non cambiano.
- CmdGlide non usa la rete e non registra ciò che scrivi.

## Sviluppo

```bash
swift test
```

`CmdGlideCore` contiene la logica dei gesti e il riconoscimento delle forme, senza dipendenze dal sistema.
`CmdGlide` contiene lettura del trackpad, azioni e interfaccia.
