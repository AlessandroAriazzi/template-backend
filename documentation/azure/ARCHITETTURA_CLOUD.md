# Architettura Cloud — Microsoft Azure

> Documento tecnico di architettura. Descrive l'infrastruttura cloud su cui è erogato il
> backend, i componenti gestiti, i flussi dati, il modello di sicurezza, la continuità operativa
> e i driver di costo. Destinato a stakeholder tecnici e al cliente finale.

---

## 1. Sintesi esecutiva

Il backend è erogato su **Microsoft Azure** con un'architettura **serverless a container**: il
compute gira su **Azure Container Apps** (scaling automatico, incluso scale-to-zero in dev), il
database è **Azure Database for PostgreSQL Flexible Server** (gestito, con alta disponibilità
zone-redundant in produzione), l'autenticazione è delegata a **Microsoft Entra External ID
(CIAM)**. I segreti sono custoditi in **Key Vault** e l'accesso avviene tramite **identità gestita**
(nessuna credenziale nel codice).

L'ambiente è replicato su **development** e **production** separati, con SKU e configurazioni di
resilienza differenziate.

---

## 2. Diagramma logico

```
                        ┌──────────────────────────────────────────────────┐
   Client web/mobile    │                     Azure                         │
        │               │                                                  │
        │  HTTPS         │   ┌──────────────────┐      ┌────────────────┐   │
        ├───────────────────▶│  Container App   │─────▶│  PostgreSQL    │   │
        │  Bearer JWT    │   │    (backend)     │ SQL  │ Flexible Server│   │
        │               │   └────────┬─────────┘      └────────────────┘   │
        │               │            │ managed identity                    │
        │  verifica      │            ▼                                     │
        │  token         │   ┌──────────────┐        ┌────────────────┐    │
        └───────────────────│    Entra     │        │   Key Vault    │    │
     verifica JWKS       │   │ External ID  │        │ (secret DB URL)│    │
                         │   └──────────────┘        └────────────────┘    │
                         │   ACR · Log Analytics · Container App Env        │
                         └──────────────────────────────────────────────────┘
```

---

## 3. Inventario componenti

| Componente | Servizio Azure | Ruolo |
|---|---|---|
| Compute applicativo | **Azure Container Apps** | Esegue il container del backend; ingress HTTPS gestito; autoscaling per repliche |
| Database | **PostgreSQL Flexible Server** | Database relazionale gestito; HA zone-redundant in prod |
| Autenticazione | **Microsoft Entra External ID (CIAM)** | Identity provider clienti; emette JWT verificati dal backend |
| Registro immagini | **Azure Container Registry (ACR)** | Repository Docker privato |
| Build immagini | **ACR Tasks** (`az acr build`) | Costruzione server-side dell'immagine (nessun Docker locale) |
| Gestione segreti | **Azure Key Vault** | Custodisce la connection string del database |
| Identità | **Managed Identity** (user-assigned) | Identità del Container App per accedere a Key Vault e ACR senza credenziali |
| Osservabilità | **Log Analytics** | Log applicativi, query, metriche |

---

## 4. Ciclo di vita di una richiesta

1. Il client invia una richiesta HTTPS con header `Authorization: Bearer <JWT>`.
2. L'**ingress** del Container App termina il TLS e instrada verso una replica sana.
3. Il backend **verifica il JWT** tramite OIDC discovery sull'authority del tenant Entra e
   validazione JWKS — firma, scadenza, emittente (`iss`), destinatario (`aud`). Chiavi in cache.
4. Il backend accede a PostgreSQL; la connection string proviene da **Key Vault**, risolta tramite
   **managed identity** (ruolo *Key Vault Secrets User*) ed esposta come variabile d'ambiente.
5. La risposta JSON torna al client. Ogni evento è tracciato su Log Analytics.

---

## 5. Autenticazione e autorizzazione

- **Identity provider**: Microsoft Entra External ID (CIAM). Gestione utenti, MFA, flussi di
  registrazione/login delegati a Entra.
- **Verifica token**: stateless, OIDC discovery + JWKS lato backend (nessun SDK Azure per la
  validazione). Nessuna sessione server-side.
- **Autorizzazione**: risorse filtrate per proprietario (`uid` da `oid`/`sub`). Isolamento per
  utente.
- **Claims normalizzati**: `{uid, email, name, email_verified}` — l'applicazione non è accoppiata
  a Entra.

---

## 6. Rete e sicurezza

| Livello | Misura |
|---|---|
| Trasporto | HTTPS gestito dall'ingress del Container App |
| Accesso ai segreti | **Managed identity** + Key Vault RBAC (*Key Vault Secrets User*); nessuna password nel codice o nello stato Terraform |
| Pull immagini | Managed identity con ruolo **AcrPull** su ACR privato |
| Database | Public access con **firewall** che consente i soli servizi Azure; password generata dalla piattaforma e custodita in Key Vault |
| Segreti | La connection string vive solo in Key Vault; iniettata a runtime come secret reference |
| Key Vault (prod) | Purge protection attiva |

> In evoluzione: integrazione VNet + private endpoint per PostgreSQL e Key Vault per rimuovere
> del tutto l'esposizione pubblica del database, se richiesto dai requisiti del cliente.

---

## 7. Alta disponibilità e continuità operativa

| Aspetto | Development | Production |
|---|---|---|
| Compute | `min_replicas = 0` (scale-to-zero) | `min_replicas = 1` (nessun cold start), fino a 5 repliche |
| Database HA | No | **Zone-redundant HA** (standby su zona secondaria, failover automatico) |
| Backup DB | Retention 7 giorni | **Retention 14 giorni** |
| SKU database | Burstable (`B_Standard_B1ms`) | General Purpose (`GP_Standard_D2ds_v5`) |
| Registry | ACR Basic | ACR Standard |

**RPO/RTO** (produzione): backup automatici con restore point-in-time; l'HA zone-redundant offre
failover automatico (RTO nell'ordine dei minuti).

---

## 8. Scalabilità

- **Compute**: Container Apps scala automaticamente il numero di repliche in base a regole
  (HTTP concurrency, CPU, code). Nessun intervento manuale.
- **Database**: scaling verticale dello SKU e dello storage; read replica disponibili.
- **Modello a domini**: *modular monolith*, evolvibile verso servizi separati.

---

## 9. Osservabilità

- **Log**: strutturati su Log Analytics, eventi applicativi tipizzati; interrogabili via KQL.
  Nessun dato sensibile loggato.
- **Metriche**: repliche attive, CPU/memoria, latenza ingress; metriche PostgreSQL native.
- **Health check**: `/health` (liveness) e `/health/db`.

---

## 10. CI/CD

Deploy automatizzato su merge nel branch di produzione: quality gate → build immagine con **ACR
Tasks** (server-side, tag = commit SHA) → aggiornamento del Container App con creazione di una
nuova **revision** (rollout senza downtime). Migrazione database come Container Apps Job one-off.
Rollback riattivando una revision precedente.

---

## 11. Driver di costo

| Voce | Modello |
|---|---|
| Container Apps | Pay-per-use (vCPU/memoria per replica attiva); ~0 a riposo in dev (scale-to-zero) |
| PostgreSQL Flexible Server | Costo per SKU + storage; HA zone-redundant raddoppia il compute DB in prod |
| ACR | Costo per SKU (Basic/Standard) + storage immagini |
| Key Vault / Log Analytics | Costi marginali (operazioni, ingestione log) |
| Rete | Egress a consumo |

Voce fissa principale in prod: PostgreSQL con HA. Il compute serverless contiene i costi in dev.

---

## 12. Modello di responsabilità

Microsoft gestisce infrastruttura fisica, hypervisor, patching dei servizi gestiti (Container
Apps, PostgreSQL, Entra). Sono a carico del team applicativo: codice, RBAC/role assignment,
configurazione firewall del database, schema dati, utenti Entra. Sicurezza **condivisa** (shared
responsibility).

---

## Riferimenti

- [SETUP_DEV.md](SETUP_DEV.md) · [SETUP_PROD.md](SETUP_PROD.md) — procedure di provisioning
- [OPERAZIONI_AZURE.md](OPERAZIONI_AZURE.md) — runbook operativo
- [../ARCHITECTURE.md](../ARCHITECTURE.md) — architettura applicativa (comune a tutti i provider)
