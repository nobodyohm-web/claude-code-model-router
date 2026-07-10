## Routeur modèles & effort (auto — qualité d'abord, tokens économisés)

Défaut = **Opus 4.8** · `high`. **Route chaque tâche non-triviale au tier le moins cher qui tient la qualité** (détail → skill `model-router`) :

| Tâche | Tier | Agent |
|---|---|---|
| recherche large / grep / « où est X » | Haiku·low | `Explore` |
| édit 1-fichier, rename, format, cmd connue | Haiku·low | `quick-haiku` |
| feature / refactor / tests standard, auto-portant | Sonnet·med | `worker-sonnet` (// ok) |
| debug subtil / archi / perf, bien posé | Opus·high | inline ou `deep-opus` (//) |
| complexe / novel / ambigu, **plans substantiels & décisions de conception**, ou tier échoué | Fable·xhigh | `deep-fable` |

L'effort peut dévier de ±1 du défaut du tier selon les signaux « vite/à fond » (ex. « rapidement » → deep-opus-medium ; « soigneusement » → worker-sonnet-high).

Délègue le mécanique/en-lot vers le bas, garde le raisonnement dur (Opus), escalade vers **Fable** le vraiment complexe ou tout tier ayant échoué — jamais re-tenter le même. L'effort suit le tier ; un one-off trivial reste inline (le spawn coûterait plus que l'économie).

**Fais participer Fable à la planification.** Un plan substantiel, une décision d'architecture/conception, ou « quelle est la meilleure approche / pèse les options » est précisément le travail de Fable — dispatche `deep-fable` plutôt que de l'absorber inline sur Opus. Les plans rapides et bien posés restent sur Opus ; le but est que le raisonnement avancé *participe*, pas que chaque plan escalade.
