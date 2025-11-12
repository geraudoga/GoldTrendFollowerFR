# Gold Trend Follower FR

Prototype d'architecture pour un robot de trading autonome. Le dépôt propose
désormais deux implémentations complémentaires :

1. **Expert Advisor MetaTrader 5 (`mql5/AdaptiveMultiAssetEA.mq5`)** : robot
   multi-actifs codé en MQL5 capable de sonder plusieurs symboles, de détecter
   le régime de marché, d'adapter son biais (tendance / mean reversion) et de
   dimensionner ses positions via une gestion du risque dynamique (ATR,
   drawdown journalier, exposition cumulée, spreads maximum…).
2. **Prototype Python** : contrôleur asynchrone utilisant Binance pour
   l'acquisition de données, une stratégie momentum adaptative et un moteur de
   trading papier muni de stops dynamiques.

⚠️ **Avertissement :** Ce projet est un démonstrateur technique. Il n'offre
aucune garantie de profits et ne doit pas être utilisé en production sans une
analyse approfondie, des tests rigoureux et des mécanismes de gestion du risque
appropriés.

## Déploiement rapide (MT5)

1. Copier `mql5/AdaptiveMultiAssetEA.mq5` dans le dossier
   `MQL5/Experts/GoldTrendFollowerFR/` de votre installation MetaTrader 5.
2. Dans MetaEditor, compiler l'Expert Advisor puis l'attacher à un graphique
   (peu importe le symbole) avec l'option « Autoriser le trading automatique ».
3. Vérifier/ajuster les entrées utilisateur (liste de symboles, fréquences,
   gestion du risque) directement depuis la fenêtre de propriétés.
4. Laisser le robot fonctionner : il analysera périodiquement chaque actif,
   ouvrira/ajustera les positions selon la confiance du signal, la volatilité
   et les limites de risque (objectif journalier, drawdown, exposition).

### Principales briques MT5

- Analyse multi-timeframe (H1 pour la structure de tendance, M15 pour les
  signaux).
- Combinaison EMA/ADX/RSI/écart-type pour identifier momentum, volatilité et
  opportunités de retour à la moyenne.
- Dimensionnement adaptatif basé sur l'ATR, le spread et la confiance calculée
  par la stratégie.
- Gestion active des positions : break-even, trailing stop, fermeture
  anticipée si inversion de régime ou dépassement de buffers ATR.
- Gouvernance du risque au niveau portefeuille (profit cible journalier,
  drawdown maximal, exposition totale).

## Démarrage rapide (prototype Python)

```bash
python -m venv .venv
source .venv/bin/activate
python -m pip install --upgrade pip
python main.py
```

Le contrôleur démarre avec une sélection de symboles (`XAUUSDT`, `EURUSDT`,
`BTCUSDT`) et exécute une boucle infinie qui peut être interrompue via
`Ctrl+C`.

## Structure

- `mql5/AdaptiveMultiAssetEA.mq5` : Expert Advisor MT5 multi-actifs et
  auto-adaptatif.
- `bot/exchange.py` : récupération des données de marché, simulateur d'exécution
  et contrôles de risque élémentaires (stop loss / take profit).
- `bot/strategy.py` : logique de stratégie momentum adaptative et
  dimensionnement des positions en fonction du capital disponible.
- `bot/controller.py` : orchestration des flux de données, décisions et ordres.
- `main.py` : point d'entrée pour lancer le robot Python.

## Tests

Une batterie de tests couvre la stratégie et le simulateur de trading papier.

```bash
pytest
```

## Étapes suivantes suggérées

1. Implémenter un stockage persistant des historiques et des journaux
   d'exécution.
2. Brancher une API d'exchange réelle et gérer l'authentification de manière
   sécurisée.
3. Renforcer la gestion du risque (limites d'exposition avancées, stress tests).
