//+------------------------------------------------------------------+
//| MagicNumbers.mqh                                                 |
//| Single source of truth for every strategy identity's magic        |
//| number. This is the entire mechanism that keeps strategies from    |
//| ever touching each other's positions (see Core/PositionUtils.mqh)  |
//| -- every engine is constructed with exactly one of these and never |
//| queries positions without filtering on it.                         |
//+------------------------------------------------------------------+
#ifndef __PORTFOLIO_MAGICNUMBERS_MQH__
#define __PORTFOLIO_MAGICNUMBERS_MQH__

#define MAGIC_ORB_TRIAL39   39390001UL
#define MAGIC_ORB_TRIAL16   16160001UL
#define MAGIC_ORB_TRIAL6     6060001UL
#define MAGIC_VWAP_PB       20260808UL   // reuses NAS100_VWAP_Pullback_EA.mq5's own original magic
#define MAGIC_SMASHDAY      20240626UL   // reuses PORTIFOLIO 2.9 NEWLY.mq5's own InpSD_Magic
#define MAGIC_GOLDSPRING       990011UL  // reuses PORTIFOLIO 2.9 NEWLY.mq5's own InpGS_Magic

#endif // __PORTFOLIO_MAGICNUMBERS_MQH__
