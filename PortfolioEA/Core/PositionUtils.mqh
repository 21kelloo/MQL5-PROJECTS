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

#include "SymbolUtils.mqh"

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

bool MagicInList(const ulong magic, const ulong &magics[])
{
   for(int m = 0; m < ArraySize(magics); m++)
      if(magics[m] == magic) return true;
   return false;
}

// Sum of (approx) dollar risk still on the table across ALL of this EA's
// magics, across EVERY SYMBOL it trades (NAS100/USTEC for ORB+VWAP, gold
// for SmashDay+GoldSpring, ...) -- for every open position, the money
// distance from current price to its SL (0 if no SL). Reads each
// position's OWN symbol directly (POSITION_SYMBOL), so no symbol list
// needs to be passed in -- magic membership alone identifies "ours".
// Used only by RiskManager's portfolio-level exposure cap; never by
// strategy logic.
double SumOpenRiskAcrossMagics(const ulong &magics[])
{
   double totalRisk = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!MagicInList((ulong)PositionGetInteger(POSITION_MAGIC), magics)) continue;

      double sl = PositionGetDouble(POSITION_SL);
      if(sl <= 0.0) continue;

      string sym = PositionGetString(POSITION_SYMBOL);
      double tickValue = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_VALUE);
      double tickSize  = SymbolInfoDouble(sym, SYMBOL_TRADE_TICK_SIZE);
      if(tickSize <= 0.0) tickSize = SymbolInfoDouble(sym, SYMBOL_POINT);
      double moneyPerPoint = (tickSize > 0.0) ? (tickValue / tickSize) : 0.0;

      double openPx = PositionGetDouble(POSITION_PRICE_OPEN);
      double vol = PositionGetDouble(POSITION_VOLUME);
      double dist = MathAbs(openPx - sl);
      totalRisk += dist * moneyPerPoint * vol;
   }
   return totalRisk;
}

// Across every symbol this EA trades -- see SumOpenRiskAcrossMagics() note.
int CountPositionsAcrossMagics(const ulong &magics[])
{
   int count = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(MagicInList((ulong)PositionGetInteger(POSITION_MAGIC), magics)) count++;
   }
   return count;
}

// Raw TRADE_ACTION_SLTP modify (breakeven/trailing), same pattern both
// source EAs already use in their own ManageTrailingStop() -- kept here
// rather than guessed off CTrade's overload set.
bool ModifyPositionSlTp(const string symbol, const ulong ticket, const double sl, const double tp)
{
   MqlTradeRequest req; MqlTradeResult res;
   ZeroMemory(req); ZeroMemory(res);
   req.action = TRADE_ACTION_SLTP;
   req.symbol = symbol;
   req.sl = sl;
   req.tp = tp;
   req.position = ticket;
   return OrderSend(req, res) && res.retcode == TRADE_RETCODE_DONE;
}

//+------------------------------------------------------------------+
//| Pending-order helpers (SmashDay/GoldSpring -- ORB/VWAP never use   |
//| pending orders, only market orders, so these were not needed       |
//| until now). Same magic-number-filtered isolation pattern as the    |
//| position helpers above.                                            |
//+------------------------------------------------------------------+
int CountPendingForMagic(const string symbol, const ulong magic)
{
   int count = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != symbol) continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != magic) continue;
      count++;
   }
   return count;
}

// Ticket of the pending order for this magic (0 if none) -- SmashDay and
// GoldSpring each keep at most one pending order at a time.
ulong GetPendingTicketForMagic(const string symbol, const ulong magic)
{
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != symbol) continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != magic) continue;
      return ticket;
   }
   return 0;
}

bool CancelOrder(const ulong ticket)
{
   MqlTradeRequest req; MqlTradeResult res;
   ZeroMemory(req); ZeroMemory(res);
   req.action = TRADE_ACTION_REMOVE;
   req.order = ticket;
   return OrderSend(req, res) && res.retcode == TRADE_RETCODE_DONE;
}

int CancelAllPendingForMagic(const string symbol, const ulong magic)
{
   int cancelled = 0;
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(OrderGetString(ORDER_SYMBOL) != symbol) continue;
      if((ulong)OrderGetInteger(ORDER_MAGIC) != magic) continue;
      if(CancelOrder(ticket)) cancelled++;
   }
   return cancelled;
}

//+------------------------------------------------------------------+
//| Emergency flatten -- RiskManager's optional daily-loss circuit       |
//| breaker (InpFlattenOnDailyLoss). Raw TRADE_ACTION_DEAL close, since   |
//| this runs from RiskManager itself, not from any one engine's own      |
//| CTrade instance -- deliberately independent of which strategy/symbol  |
//| owns the position, unlike every other close in this EA.                |
//+------------------------------------------------------------------+
bool ClosePositionByTicket(const ulong ticket, const int deviationPoints)
{
   if(!PositionSelectByTicket(ticket)) return false;
   string sym = PositionGetString(POSITION_SYMBOL);
   long posType = PositionGetInteger(POSITION_TYPE);
   double vol = PositionGetDouble(POSITION_VOLUME);

   MqlTradeRequest req; MqlTradeResult res;
   ZeroMemory(req); ZeroMemory(res);
   req.action = TRADE_ACTION_DEAL;
   req.symbol = sym;
   req.volume = vol;
   req.position = ticket;
   req.type = (posType == POSITION_TYPE_BUY) ? ORDER_TYPE_SELL : ORDER_TYPE_BUY;
   req.price = (req.type == ORDER_TYPE_SELL) ? SymbolInfoDouble(sym, SYMBOL_BID) : SymbolInfoDouble(sym, SYMBOL_ASK);
   req.deviation = deviationPoints;
   req.type_filling = GetFillingModeForSymbol(sym);
   return OrderSend(req, res) && res.retcode == TRADE_RETCODE_DONE;
}

// Closes EVERY open position and cancels EVERY pending order across ALL
// of this EA's magics, across every symbol -- the daily-loss circuit
// breaker. Returns (positions closed, pendings cancelled).
void FlattenAllForMagics(const ulong &magics[], const int deviationPoints, int &positionsClosedOut, int &pendingsCancelledOut)
{
   positionsClosedOut = 0; pendingsCancelledOut = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0) continue;
      if(!MagicInList((ulong)PositionGetInteger(POSITION_MAGIC), magics)) continue;
      if(ClosePositionByTicket(ticket, deviationPoints)) positionsClosedOut++;
   }
   for(int i = OrdersTotal() - 1; i >= 0; i--)
   {
      ulong ticket = OrderGetTicket(i);
      if(ticket == 0) continue;
      if(!MagicInList((ulong)OrderGetInteger(ORDER_MAGIC), magics)) continue;
      if(CancelOrder(ticket)) pendingsCancelledOut++;
   }
}

#endif // __PORTFOLIO_POSITIONUTILS_MQH__
