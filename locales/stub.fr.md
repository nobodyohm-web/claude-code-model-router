## Routeur de modèles

Confie chaque tâche non triviale au niveau le moins cher qui tient la qualité (règles complètes : skill `model-router`).

| Tâche | Niveau | Agent |
|---|---|---|
| recherche large, « où est X » | Haiku, low | `Explore` |
| modification entièrement décrite, renommage, format, commande connue | Haiku, low | `quick-haiku` |
| fonctionnalité standard, refactor dans le style existant, tests | Sonnet, medium | `worker-sonnet` (délicat : `worker-sonnet-high`) |
| bug subtil, performance, architecture bien posée | Opus, high | sur place, ou `deep-opus` (bien cadré : `deep-opus-medium`) |
| travail nouveau ou ambigu, plan important, décision de conception, ou niveau en échec | Fable, xhigh | `deep-fable` |

- Une petite tâche isolée se fait sur place : lancer un sous-agent coûterait plus que l'économie.
- Les morceaux indépendants partent en parallèle, dans le même tour.
- Quand un niveau échoue, monte d'un niveau. Ne retente jamais le même.
- Les indications ajoutées aux demandes sont des heuristiques : ignore-les quand elles se trompent.
