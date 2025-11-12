#property copyright "Gold Trend Follower"
#property link      "https://example.com"
#property version   "1.00"
#property strict
#property description "Expert Advisor multi-actifs avec adaptation de régime"
#property description "Analyse multi-timeframe et gestion dynamique du risque"

#include <Trade\Trade.mqh>

input string  InpSymbols                 = "XAUUSD,EURUSD,BTCUSD"; // Liste des symboles surveillés
input ENUM_TIMEFRAMES InpTrendTF         = PERIOD_H1;                // Période principale pour la détection de tendance
input ENUM_TIMEFRAMES InpSignalTF        = PERIOD_M15;               // Période pour les signaux d'entrée
input double InpRiskPerTrade             = 0.50;                     // Pourcentage du capital risqué par position
input double InpMaxPortfolioRisk         = 3.00;                     // Pourcentage max d'exposition cumulée
input double InpDailyProfitTarget        = 2.50;                     // Profit journalier cible (%) avant pause auto
input double InpDailyDrawdownLimit       = 2.00;                     // Drawdown journalier max (%)
input double InpATRMultiplierSL          = 2.8;                      // Multiplicateur ATR pour stop loss
input double InpATRMultiplierTP          = 4.5;                      // Multiplicateur ATR pour take profit
input int    InpMinADX                   = 18;                       // Seuil ADX pour les phases de tendance
input int    InpRSIUpper                 = 62;                       // Seuil RSI pour momentum haussier
input int    InpRSILower                 = 38;                       // Seuil RSI pour momentum baissier
input int    InpStdLookback              = 34;                       // Fenêtre de volatilité pour l'écart-type
input int    InpMeanPeriod               = 55;                       // Période moyenne pour le bias de prix
input int    InpFastTrendPeriod          = 21;                       // EMA rapide pour tendance
input int    InpSlowTrendPeriod          = 89;                       // EMA lente pour tendance
input int    InpMomentumPeriod           = 14;                       // Période RSI / ADX
input int    InpCoolDownMinutes          = 45;                       // Minutes minimales entre deux entrées sur un symbole
input int    InpTimerSeconds             = 15;                       // Fréquence d'analyse (secondes)
input bool   InpUseBreakEven             = true;                     // Activation du break-even adaptatif
input bool   InpUseTrailing              = true;                     // Activation du trailing stop dynamique
input ulong  InpMagicNumber              = 987654321;                // Magic number de l'Expert Advisor
input double InpMaxSpreadPoints          = 80;                       // Spread maximum autorisé (points)
input double InpReentryBufferATR         = 0.8;                      // Buffer ATR avant une réouverture dans le même sens
input bool   InpAllowHedge               = false;                    // Autoriser les positions opposées sur un même symbole
input double InpMinConfidence            = 0.35;                     // Confiance minimale pour initier une position

struct SymbolState
{
   string   name;
   int      maFastTrendHandle;
   int      maSlowTrendHandle;
   int      maBasisHandle;
   int      rsiHandle;
   int      adxMainHandle;
   int      adxPlusHandle;
   int      adxMinusHandle;
   int      atrHandle;
   int      stdHandle;
   datetime lastSignalBar;
   datetime lastTradeTime;
   double   adaptiveBias;
   double   lastATR;
   double   lastStdDev;
   double   lastTrendStrength;
   double   lastMomentumBias;
   double   lastMeanDeviation;
   double   lastConfidence;
};

CTrade trade;
SymbolState states[];
int symbolTotal = 0;
int gTradingDay = -1;
double gDayStartEquity = 0.0;
double gDailyHighEquity = 0.0;
double gDailyLowEquity  = 0.0;
bool gTradingSuspended  = false;

int OnInit()
{
   trade.SetExpertMagicNumber(InpMagicNumber);
   trade.SetTypeFillingBySymbol(NULL);

   string parts[];
   int count = StringSplit(InpSymbols, ',', parts);
   if(count <= 0)
   {
      Print("[INIT] Aucun symbole fourni, arrêt.");
      return(INIT_PARAMETERS_INCORRECT);
   }

   ArrayResize(states, count);
   symbolTotal = count;

   for(int i = 0; i < count; ++i)
   {
      string symbol = Trim(parts[i]);
      if(symbol == "")
      {
         PrintFormat("[INIT] Symbole vide détecté à l'indice %d", i);
         continue;
      }

      if(!SymbolSelect(symbol, true))
      {
         PrintFormat("[INIT] Impossible de sélectionner le symbole %s", symbol);
         return(INIT_FAILED);
      }

      SymbolState &state = states[i];
      state.name = symbol;
      state.maFastTrendHandle = iMA(symbol, InpTrendTF, InpFastTrendPeriod, 0, MODE_EMA, PRICE_CLOSE);
      state.maSlowTrendHandle = iMA(symbol, InpTrendTF, InpSlowTrendPeriod, 0, MODE_EMA, PRICE_CLOSE);
      state.maBasisHandle     = iMA(symbol, InpSignalTF, InpMeanPeriod, 0, MODE_EMA, PRICE_CLOSE);
      int adxHandle           = iADX(symbol, InpSignalTF, InpMomentumPeriod);
      state.adxMainHandle     = adxHandle;
      state.adxPlusHandle     = adxHandle;
      state.adxMinusHandle    = adxHandle;
      state.rsiHandle         = iRSI(symbol, InpSignalTF, InpMomentumPeriod, PRICE_CLOSE);
      state.atrHandle         = iATR(symbol, InpSignalTF, InpMomentumPeriod);
      state.stdHandle         = iStdDev(symbol, InpSignalTF, InpStdLookback, 0, MODE_EMA, PRICE_CLOSE);
      state.lastSignalBar     = 0;
      state.lastTradeTime     = 0;
      state.adaptiveBias      = 0.0;
      state.lastATR           = 0.0;
      state.lastStdDev        = 0.0;
      state.lastTrendStrength = 0.0;
      state.lastMomentumBias  = 0.0;
      state.lastMeanDeviation = 0.0;
      state.lastConfidence    = 0.0;

      if(state.maFastTrendHandle == INVALID_HANDLE || state.maSlowTrendHandle == INVALID_HANDLE ||
         state.maBasisHandle == INVALID_HANDLE || state.rsiHandle == INVALID_HANDLE ||
         state.adxMainHandle == INVALID_HANDLE || state.atrHandle == INVALID_HANDLE ||
         state.stdHandle == INVALID_HANDLE)
      {
         PrintFormat("[INIT] Création des indicateurs échouée pour %s", symbol);
         return(INIT_FAILED);
      }
   }

   EventSetTimer(InpTimerSeconds);
   Print("[INIT] Expert Advisor initialisé. Analyse multi-actifs active.");
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   for(int i = 0; i < ArraySize(states); ++i)
   {
      SymbolState &state = states[i];
      IndicatorRelease(state.maFastTrendHandle);
      IndicatorRelease(state.maSlowTrendHandle);
      IndicatorRelease(state.maBasisHandle);
      IndicatorRelease(state.rsiHandle);
      IndicatorRelease(state.adxMainHandle);
      IndicatorRelease(state.atrHandle);
      IndicatorRelease(state.stdHandle);
   }
}

void OnTick()
{
   // Analyse pilotée par minuterie pour lisser la charge CPU.
}

void OnTimer()
{
   UpdateDailyLimits();

   for(int i = 0; i < symbolTotal; ++i)
   {
      ProcessSymbol(states[i]);
   }
}

string Trim(string value)
{
   StringTrimLeft(value);
   StringTrimRight(value);
   return(value);
}

void UpdateDailyLimits()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int dayStamp = dt.year * 10000 + dt.mon * 100 + dt.day;

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   if(equity <= 0.0)
      return;
   if(gTradingDay != dayStamp)
   {
      gTradingDay      = dayStamp;
      gDayStartEquity  = equity;
      gDailyHighEquity = equity;
      gDailyLowEquity  = equity;
      gTradingSuspended = false;
      PrintFormat("[RISK] Nouvelle session détectée (%d). Equity de départ: %.2f", dayStamp, equity);
   }

   gDailyHighEquity = MathMax(gDailyHighEquity, equity);
   gDailyLowEquity  = MathMin(gDailyLowEquity, equity);

   if(gDayStartEquity <= 0.0)
      return;

   double changePct = (equity - gDayStartEquity) / gDayStartEquity * 100.0;
   double drawdownPct = (equity - gDailyHighEquity) / gDailyHighEquity * 100.0;

   if(changePct >= InpDailyProfitTarget)
   {
      if(!gTradingSuspended)
         PrintFormat("[RISK] Objectif journalier atteint (%.2f%%). Passage en mode observation.", changePct);
      gTradingSuspended = true;
   }
   else if(drawdownPct <= -InpDailyDrawdownLimit)
   {
      if(!gTradingSuspended)
      {
         PrintFormat("[RISK] Drawdown journalier %.2f%% dépassé. Fermeture des positions et pause.", drawdownPct);
         CloseAllPositions();
      }
      gTradingSuspended = true;
   }
}

void CloseAllPositions()
{
   for(int i = PositionsTotal() - 1; i >= 0; --i)
   {
      if(!PositionSelectByIndex(i))
         continue;

      string symbol = PositionGetString(POSITION_SYMBOL);
      ulong  magic  = (ulong)PositionGetInteger(POSITION_MAGIC);
      if(magic != InpMagicNumber)
         continue;

      ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      if(type == POSITION_TYPE_BUY || type == POSITION_TYPE_SELL)
         trade.PositionClose(symbol);
   }
}

struct MarketContext;

void ProcessSymbol(SymbolState &state)
{
   if(state.name == "")
      return;

   if(!RefreshRatesFor(state.name))
      return;

   datetime signalTime = GetBarTime(state.name, InpSignalTF, 1);
   if(signalTime == 0 || signalTime == state.lastSignalBar)
      return;

   state.lastSignalBar = signalTime;

   MarketContext ctx;
   if(!BuildMarketContext(state, ctx))
      return;

   state.lastATR           = ctx.atr;
   state.lastStdDev        = ctx.stdDeviation;
   state.lastTrendStrength = ctx.trendScore;
   state.lastMomentumBias  = ctx.momentumScore;
   state.lastMeanDeviation = ctx.meanDeviation;
   state.lastConfidence    = ctx.confidence;
   state.adaptiveBias      = 0.85 * state.adaptiveBias + 0.15 * ctx.regimeBias;

   ManageOpenPosition(state, ctx);

   if(gTradingSuspended)
      return;

   if(ctx.confidence < InpMinConfidence)
      return;

   if(!IsSpreadAcceptable(state.name))
      return;

   if(!CheckCoolDown(state))
      return;

   AttemptEntry(state, ctx);
}

struct MarketContext
{
   double atr;
   double trendScore;
   double momentumScore;
   double meanDeviation;
   double stdDeviation;
   double confidence;
   double regimeBias;
   int    direction; // -1, 0, 1
   double stopDistance;
   double targetDistance;
   double entryPrice;
};

bool BuildMarketContext(SymbolState &state, MarketContext &ctx)
{
   double fastTrend = GetIndicatorValue(state.maFastTrendHandle, 0, 1);
   double slowTrend = GetIndicatorValue(state.maSlowTrendHandle, 0, 1);
   double basis     = GetIndicatorValue(state.maBasisHandle, 0, 1);
   double rsi       = GetIndicatorValue(state.rsiHandle, 0, 1);
   double adxMain   = GetIndicatorValue(state.adxMainHandle, 0, 1);
   double adxPlus   = GetIndicatorValue(state.adxPlusHandle, 1, 1);
   double adxMinus  = GetIndicatorValue(state.adxMinusHandle, 2, 1);
   double atr       = GetIndicatorValue(state.atrHandle, 0, 1);
   double stdDev    = GetIndicatorValue(state.stdHandle, 0, 1);

   if(fastTrend == EMPTY_VALUE || slowTrend == EMPTY_VALUE || basis == EMPTY_VALUE ||
      rsi == EMPTY_VALUE || adxMain == EMPTY_VALUE || atr == EMPTY_VALUE || stdDev == EMPTY_VALUE)
   {
      PrintFormat("[CTX] Indicateurs insuffisants pour %s", state.name);
      return(false);
   }

   double price = iClose(state.name, InpSignalTF, 1);
   if(price <= 0.0)
      return(false);

   ctx.atr          = atr;
   ctx.stdDeviation = stdDev;

   double slope = (fastTrend - slowTrend);
   ctx.trendScore = NormalizeScore(slope / (atr * SymbolPoint(state.name)));

   double momentum = 0.0;
   double adxSlope = NormalizeScore(adxMain - InpMinADX);
   double rsiScore = NormalizeScore((rsi - 50.0) / 50.0);
   double rsiUpperBias = NormalizeScore((rsi - InpRSIUpper) / 50.0);
   double rsiLowerBias = NormalizeScore((InpRSILower - rsi) / 50.0);
   momentum = 0.6 * adxSlope + 0.4 * rsiScore;
   if(rsi > InpRSIUpper)
      momentum += 0.1 * rsiUpperBias;
   else if(rsi < InpRSILower)
      momentum -= 0.1 * rsiLowerBias;

   double plusMinusDiff = NormalizeScore((adxPlus - adxMinus) / 100.0);
   ctx.momentumScore = 0.6 * momentum + 0.4 * plusMinusDiff;

   ctx.meanDeviation = NormalizeScore((price - basis) / (stdDev == 0.0 ? atr : stdDev));

   double trendWeight    = MathMin(1.0, MathMax(0.0, (MathAbs(ctx.trendScore) + adxMain / 50.0) / 2.0));
   double meanRevertBias = -ctx.meanDeviation * (1.0 - trendWeight);

   ctx.regimeBias = 0.7 * ctx.trendScore + 0.3 * meanRevertBias;

   double combined = 0.45 * ctx.trendScore + 0.35 * ctx.momentumScore + 0.2 * meanRevertBias + 0.15 * state.adaptiveBias;
   ctx.confidence = MathMin(1.0, MathMax(0.0, MathAbs(combined)));

   ctx.direction = 0;
   if(combined > 0.0)
      ctx.direction = 1;
   else if(combined < 0.0)
      ctx.direction = -1;

   ctx.stopDistance   = InpATRMultiplierSL * atr;
   ctx.targetDistance = InpATRMultiplierTP * atr;
   ctx.entryPrice     = price;

   return(true);
}

double SymbolPoint(const string symbol)
{
   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   if(point <= 0.0)
      point = _Point;
   return(point);
}

bool RefreshRatesFor(const string symbol)
{
   MqlTick tick;
   if(!SymbolInfoTick(symbol, tick))
   {
      PrintFormat("[TICK] Impossible de récupérer le tick pour %s", symbol);
      return(false);
   }
   return(true);
}

datetime GetBarTime(const string symbol, ENUM_TIMEFRAMES tf, const int shift)
{
   datetime timeArr[];
   if(CopyTime(symbol, tf, shift, 1, timeArr) != 1)
      return(0);
   return(timeArr[0]);
}

double GetIndicatorValue(const int handle, const int buffer, const int shift)
{
   if(handle == INVALID_HANDLE)
      return(EMPTY_VALUE);

   double values[];
   if(CopyBuffer(handle, buffer, shift, 1, values) != 1)
      return(EMPTY_VALUE);
   return(values[0]);
}

double NormalizeScore(const double value)
{
   double clipped = MathMax(-3.0, MathMin(3.0, value));
   return(clipped / 3.0);
}

bool CheckCoolDown(SymbolState &state)
{
   if(state.lastTradeTime == 0)
      return(true);

   datetime now = TimeCurrent();
   if((now - state.lastTradeTime) >= InpCoolDownMinutes * 60)
      return(true);

   double timeLeft = (double)(InpCoolDownMinutes * 60 - (now - state.lastTradeTime)) / 60.0;
   PrintFormat("[FLOW] Cooldown actif sur %s (%.1f min restantes)", state.name, timeLeft);
   return(false);
}

bool IsSpreadAcceptable(const string symbol)
{
   double spread = SymbolInfoInteger(symbol, SYMBOL_SPREAD);
   if(spread < 0)
      spread = (int)(SymbolInfoDouble(symbol, SYMBOL_ASK) - SymbolInfoDouble(symbol, SYMBOL_BID)) / SymbolPoint(symbol);

   if(spread > InpMaxSpreadPoints)
   {
      PrintFormat("[FLOW] Spread trop large sur %s : %d points", symbol, (int)spread);
      return(false);
   }
   return(true);
}

bool CheckPortfolioExposure(const string symbol, const int direction, const double volume, const double entryPrice)
{
   if(direction == 0 || volume <= 0.0)
      return(true);

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   if(equity <= 0.0)
      return(false);

   double exposure = 0.0;

   for(int i = PositionsTotal() - 1; i >= 0; --i)
   {
      if(!PositionSelectByIndex(i))
         continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;

      ENUM_POSITION_TYPE posType = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      int posDirection = posType == POSITION_TYPE_BUY ? 1 : (posType == POSITION_TYPE_SELL ? -1 : 0);
      if(direction * posDirection <= 0 && !InpAllowHedge)
         continue;

      double posVolume = PositionGetDouble(POSITION_VOLUME);
      string posSymbol = PositionGetString(POSITION_SYMBOL);
      double contractSize = SymbolInfoDouble(posSymbol, SYMBOL_TRADE_CONTRACT_SIZE);
      if(contractSize <= 0.0)
         contractSize = 1.0;
      double price = PositionGetDouble(POSITION_PRICE_CURRENT);
      exposure += MathAbs(posVolume * contractSize * price);
   }

   double contractSizeNew = SymbolInfoDouble(symbol, SYMBOL_TRADE_CONTRACT_SIZE);
   if(contractSizeNew <= 0.0)
      contractSizeNew = 1.0;
   double projected = MathAbs(volume * contractSizeNew * entryPrice);
   exposure += projected;

   double exposurePct = exposure / equity * 100.0;
   if(exposurePct >= InpMaxPortfolioRisk)
   {
      PrintFormat("[RISK] Exposition projetée %.2f%% >= %.2f%%, blocage de l'ordre %s", exposurePct, InpMaxPortfolioRisk, symbol);
      return(false);
   }

   return(true);
}

void AttemptEntry(SymbolState &state, MarketContext &ctx)
{
   if(ctx.direction == 0)
      return;

   if(!InpAllowHedge)
   {
      if(PositionSelect(state.name))
      {
         ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
         if((ctx.direction > 0 && type == POSITION_TYPE_BUY) || (ctx.direction < 0 && type == POSITION_TYPE_SELL))
         {
            PrintFormat("[FLOW] Position %s déjà ouverte dans le même sens", state.name);
            return;
         }
      }
   }

   double volume = CalculateVolume(state.name, ctx.stopDistance, ctx.confidence);
   if(volume <= 0.0)
   {
      PrintFormat("[RISK] Volume nul pour %s", state.name);
      return;
   }

   if(!CheckPortfolioExposure(state.name, ctx.direction, volume, ctx.entryPrice))
      return;

   double sl = 0.0, tp = 0.0;
   if(ctx.direction > 0)
   {
      sl = ctx.entryPrice - ctx.stopDistance;
      tp = ctx.entryPrice + ctx.targetDistance;
   }
   else
   {
      sl = ctx.entryPrice + ctx.stopDistance;
      tp = ctx.entryPrice - ctx.targetDistance;
   }

   string comment = StringFormat("GTF-ADX%.0f-RSI%.0f", state.lastTrendStrength * 100.0, state.lastMomentumBias * 100.0);
   trade.SetTypeFillingBySymbol(state.name);
   trade.SetDeviationInPoints(5);
   bool result = trade.PositionOpen(state.name, ctx.direction > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL, volume, 0.0, sl, tp, comment);
   if(result)
   {
      state.lastTradeTime = TimeCurrent();
      PrintFormat("[ORDER] %s %.2f lots %s SL %.2f TP %.2f (conf %.2f)",
                  state.name,
                  volume,
                  ctx.direction > 0 ? "BUY" : "SELL",
                  sl,
                  tp,
                  ctx.confidence);
   }
   else
   {
      PrintFormat("[ORDER] Echec ouverture %s erreur %d", state.name, GetLastError());
   }
}

double CalculateVolume(const string symbol, const double stopDistance, const double confidence)
{
   if(stopDistance <= 0.0)
      return(0.0);

   double equity = AccountInfoDouble(ACCOUNT_EQUITY);
   if(equity <= 0.0)
      return(0.0);

   double risk = InpRiskPerTrade * confidence;
   double riskValue = equity * risk / 100.0;
   if(riskValue <= 0.0)
      return(0.0);

   double tickValue = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);

   if(tickValue <= 0.0 || tickSize <= 0.0)
      return(0.0);

   double valuePerPoint = tickSize > 0.0 ? tickValue / tickSize : 0.0;
   if(valuePerPoint <= 0.0)
      return(0.0);
   double stopPoints = stopDistance / SymbolPoint(symbol);

   double volume = riskValue / (stopPoints * valuePerPoint);
   volume = MathMin(volume, SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX));
   volume = MathMax(volume, SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN));
   volume = NormalizeDouble(volume, (int)SymbolInfoInteger(symbol, SYMBOL_VOLUME_DIGITS));

   double step = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);
   if(step > 0.0)
      volume = MathFloor(volume / step) * step;

   double volumeMin = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
   if(volume < volumeMin)
      volume = volumeMin;

   if(!trade.CheckVolume(symbol, volume, 0.0))
   {
      PrintFormat("[RISK] Volume %.2f non valide pour %s", volume, symbol);
      return(0.0);
   }

   return(volume);
}

void ManageOpenPosition(SymbolState &state, const MarketContext &ctx)
{
   if(!PositionSelect(state.name))
      return;

   ulong magic = (ulong)PositionGetInteger(POSITION_MAGIC);
   if(magic != InpMagicNumber)
      return;

   ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
   double volume = PositionGetDouble(POSITION_VOLUME);
   double sl     = PositionGetDouble(POSITION_SL);
   double tp     = PositionGetDouble(POSITION_TP);
   double priceOpen = PositionGetDouble(POSITION_PRICE_OPEN);
   double priceCurrent = PositionGetDouble(POSITION_PRICE_CURRENT);

   double atr = ctx.atr;
   if(atr <= 0.0)
      atr = state.lastATR;

   if(atr <= 0.0)
      return;

   double minProtect = InpATRMultiplierSL * atr;
   double trailDist  = MathMax(atr * 1.5, minProtect * 0.5);

   if(InpUseBreakEven)
   {
      double breakEvenTrigger = atr * 1.2;
      if(type == POSITION_TYPE_BUY)
      {
         if((priceCurrent - priceOpen) >= breakEvenTrigger)
         {
            double newSL = MathMax(sl, priceOpen + SymbolPoint(state.name) * 2);
            if(newSL > sl)
            {
               trade.PositionModify(state.name, newSL, tp);
               PrintFormat("[MANAGE] Break-even BUY %s -> %.2f", state.name, newSL);
            }
         }
      }
      else if(type == POSITION_TYPE_SELL)
      {
         if((priceOpen - priceCurrent) >= breakEvenTrigger)
         {
            double newSL = MathMin(sl, priceOpen - SymbolPoint(state.name) * 2);
            if(newSL < sl || sl == 0.0)
            {
               trade.PositionModify(state.name, newSL, tp);
               PrintFormat("[MANAGE] Break-even SELL %s -> %.2f", state.name, newSL);
            }
         }
      }
   }

   if(InpUseTrailing)
   {
      if(type == POSITION_TYPE_BUY)
      {
         double targetSL = priceCurrent - trailDist;
         if(targetSL > sl)
         {
            trade.PositionModify(state.name, targetSL, tp);
            PrintFormat("[MANAGE] Trailing BUY %s SL -> %.2f", state.name, targetSL);
         }
      }
      else if(type == POSITION_TYPE_SELL)
      {
         double targetSL = priceCurrent + trailDist;
         if(targetSL < sl || sl == 0.0)
         {
            trade.PositionModify(state.name, targetSL, tp);
            PrintFormat("[MANAGE] Trailing SELL %s SL -> %.2f", state.name, targetSL);
         }
      }
   }

   if(ctx.confidence < (InpMinConfidence * 0.5))
   {
      if(ctx.direction > 0 && type == POSITION_TYPE_SELL)
      {
         PrintFormat("[MANAGE] Inversion détectée %s, fermeture SELL", state.name);
         trade.PositionClose(state.name);
         state.lastTradeTime = TimeCurrent();
      }
      else if(ctx.direction < 0 && type == POSITION_TYPE_BUY)
      {
         PrintFormat("[MANAGE] Inversion détectée %s, fermeture BUY", state.name);
         trade.PositionClose(state.name);
         state.lastTradeTime = TimeCurrent();
      }
   }

   if(InpReentryBufferATR > 0.0)
   {
      if(type == POSITION_TYPE_BUY && ctx.direction < 0)
      {
         double buffer = InpReentryBufferATR * atr;
         if(priceCurrent < priceOpen - buffer)
         {
            PrintFormat("[MANAGE] Buffer re-entry SELL déclenché pour %s", state.name);
            trade.PositionClose(state.name);
         }
      }
      if(type == POSITION_TYPE_SELL && ctx.direction > 0)
      {
         double buffer = InpReentryBufferATR * atr;
         if(priceCurrent > priceOpen + buffer)
         {
            PrintFormat("[MANAGE] Buffer re-entry BUY déclenché pour %s", state.name);
            trade.PositionClose(state.name);
         }
      }
   }
}
