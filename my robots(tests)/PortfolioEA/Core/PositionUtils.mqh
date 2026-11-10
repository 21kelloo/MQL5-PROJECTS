//+------------------------------------------------------------------+
//| PositionUtils.mqh                                                |
//| Magic-number-filtered position helpers. Generalizes the nearly    |
//| identical PositionExistsForEA()/CountOurPositions() loops that    |
//| both source EAs duplicate. Every strategy engine in this EA calls |
//| these with ONLY its own magic number, which is the entire         |
//| mechanism that keeps one strategy from ever seeing or touching     |
//| another strategy's positions (see README's "Strategy isolation"). |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_POSITIONUTILS_MQH__
#define __PORTFOLIO_POSITIONUTILS_MQH__

int CountPositionsForMagic(const string symbol, const ulong magic)
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != magic) continue;
      count++;
   }
   return count;
}

bool PositionExistsForMagic(const string symbol, const ulong magic)
{
   return CountPositionsForMagic(symbol, magic) > 0;
}

// Returns the ticket of the (assumed-single) open position for this
// magic, or 0 if none. Every engine in this EA enforces "one position
// at a time" itself (mirroring both source EAs), so returning the first
// match is unambiguous in practice.
ulong GetPositionTicketForMagic(const string symbol, const ulong magic)
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol) continue;
      if((ulong)PositionGetInteger(POSITION_MAGIC) != magic) continue;
      return ticket;
   }
   return 0;
}

// Sum of (approx) dollar risk still on the table across ALL of this
// EA's magics for `symbol` -- i.e. for every open position, the money
// distance from current price to its SL (0 if no SL). Used only by
// RiskManager's portfolio-level exposure cap; never by strategy logic.
double SumOpenRiskAcrossMagics(const string symbol, const ulong &magics[])
{
   double totalRisk = 0.0;
   double tickValue = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
   double tickSize  = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tickSize <= 0.0) tickSize = SymbolInfoDouble(symbol, SYMBOL_POINT);
   double moneyPerPoint = (tickSize > 0.0) ? (tickValue / tickSize) : 0.0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol) continue;
      ulong posMagic = (ulong)PositionGetInteger(POSITION_MAGIC);

      bool ours = false;
      for(int m = 0; m < ArraySize(magics); m++)
         if(magics[m] == posMagic) { ours = true; break; }
      if(!ours) continue;

      double sl = PositionGetDouble(POSITION_SL);
      if(sl <= 0.0) continue;
      double openPx = PositionGetDouble(POSITION_PRICE_OPEN);
      double vol = PositionGetDouble(POSITION_VOLUME);
      double dist = MathAbs(openPx - sl);
      totalRisk += dist * moneyPerPoint * vol;
   }
   return totalRisk;
}

int CountPositionsAcrossMagics(const string symbol, const ulong &magics[])
{
   int count = 0;
   for(int m = 0; m < ArraySize(magics); m++)
      count += CountPositionsForMagic(symbol, magics[m]);
   return count;
}

#endif // __PORTFOLIO_POSITIONUTILS_MQH__
