## Routeur modèles & effort (auto — qualité d'abord, tokens économisés)

Défaut = **Opus 4.8** · `high`. **Route chaque tâche non-triviale au tier le moins cher qui tient la qualité** (détail → skill `model-router`) :

| Tâche | Tier | Agent |
|---|---|---|
| recherche large / grep / « où est X » | Haiku·low | `Explore` |
| édit 1-fichier, rename, format, cmd connue | Haiku·low | `quick-haiku` |
| feature / refactor / tests standard, auto-portant | Sonnet·med | `worker-sonnet` (// ok) |
| debug subtil / archi / perf, bien posé | Opus·high | inline ou `deep-opus` (//) |
| complexe / novel / ambigu, ou tier échoué | Fable·xhigh | `deep-fable` |

Délègue le mécanique/en-lot vers le bas, garde le raisonnement dur (Opus), escalade vers **Fable** le vraiment complexe ou tout tier ayant échoué — jamais re-tenter le même. L'effort suit le tier ; un one-off trivial reste inline (le spawn coûterait plus que l'économie).
