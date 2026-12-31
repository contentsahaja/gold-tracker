//+------------------------------------------------------------------+
//| GoldTrackerEA.mq4                                                |
//| Baca struktur SMC untuk D1 H4 H1 M30 M15 M5, letak limit order,  |
//| dan hantar status ke GitHub untuk dipaparkan oleh page tracker.  |
//| Pasang pada SATU chart gold sahaja (timeframe apa pun).          |
//+------------------------------------------------------------------+
#property strict
#property version "1.10"

input string  A_ = "===== AUTO TRADING =====";
input bool    AutoTrade        = false;  // Hidupkan auto trading
input bool    AllowRealAccount = false;  // Benarkan akaun REAL (false = demo sahaja)
input double  RiskPercent      = 0;      // Risiko setiap trade, % baki (WAJIB isi)
input int     MaxPositions     = 0;      // Maksimum order serentak (WAJIB isi)
input double  MaxDailyLossPct  = 0;      // Had rugi harian, % ekuiti awal hari (WAJIB isi)
input double  MaxLot           = 0.10;   // Lot paling besar bagi satu order
input double  MaxSpread        = 0.60;   // Spread paling besar, dalam harga (USD)
input bool    TradeD1  = true;
input bool    TradeH4  = true;
input bool    TradeH1  = true;
input bool    TradeM30 = true;
input bool    TradeM15 = true;
input bool    TradeM5  = true;
input int     MagicBase = 770100;        // Nombor pengenalan order EA ini

input string  B_ = "===== STRATEGI =====";
input int     SwingLen   = 3;            // Bar kiri/kanan untuk sahkan swing
input double  MinRR      = 2.0;          // RR minimum
input double  DefaultRR  = 3.0;          // RR jika tiada liquidity yang sesuai
input double  MaxRR      = 6.0;          // RR maksimum
input int     MaxAgeBars = 20;           // Setup luput selepas berapa bar
input int     MinScore   = 5;            // Skor minimum daripada 8

input string  C_ = "===== GITHUB =====";
input string  GitHubRepo  = "";          // GitHubRepo: contoh ali123/gold-tracker
input string  GitHubToken = "";          // GitHubToken: tampal kod github_pat_...
input int     PushSeconds = 120;         // Hantar setiap berapa saat (min 60)

input string  D_ = "===== PANEL DAN AMARAN =====";
input bool    ShowPanel   = true;        // Tunjuk panel atas chart
input bool    ShowLines   = true;        // Tunjuk garisan entry, SL dan TP
input int     PanelFont   = 10;          // Saiz tulisan panel (8 hingga 16)
input bool    PopupAlert  = false;       // Popup dan bunyi bila ada setup baru
input bool    PhoneAlert  = false;       // Hantar ke telefon (perlu MetaQuotes ID)

#define VER   "1.10"
#define C_BG    0x22101B
#define C_LINE  0x4F3246
#define C_INK   0xEEF4FB
#define C_DIM   0xC4AEBF
#define C_BUY   0xA4E04F
#define C_SELL  0x687DFF
#define C_GOLD  0x63CDF4

#define NTF   6
#define NBARS 400
#define NOUT  120
#define MAXSW 400

struct Setup
{
   bool     on;
   int      dir;       // 1 = buy, -1 = sell
   int      state;     // 0 = tunggu retest, 1 = entry disentuh
   int      bar;
   datetime time;      // masa bar yang pecah struktur (ID setup)
   double   entry, sl, tp, rr, zhi, zlo;
   datetime ztime;
   bool     fvg, disc, disp;
   int      age, score, checks;
   bool     ok;
};

struct Mark { datetime t; double p; int k; };   // k: 1 HH, 2 LH, 3 HL, 4 LL
struct Ev   { datetime t; double p; int dir; bool mss; };

struct TF
{
   bool   ready;
   int    trend;
   double e9, e21, close;
   Setup  s;
   Mark   m[10];
   int    nm;
   Ev     ev[4];
   int    nev;
};

TF       g[NTF];
int      TFS[NTF]   = {1440, 240, 60, 30, 15, 5};
string   NAMES[NTF] = {"D1", "H4", "H1", "M30", "M15", "M5"};
datetime gRetry[NTF];
MqlRates r[];
double   sp[MAXSW];  int sb[MAXSW];  int stp[MAXSW];  int ns = 0;
int      gOff = 0;               // masa broker tolak UTC, saat
datetime gLastPush = 0, gLastRun = 0;
string   gMsg = "", gPushMsg = "", gRefId = "";
int      gSel = -1;              // timeframe yang garisannya dipilih, -1 = automatik
bool     gMini = false;          // panel dikecilkan
datetime gLastOk = 0, gLastTick = 0;
datetime gSeen[NTF];
bool     gFirst = true;
int      gAuto = 0;              // 1 = boleh letak order baru

//+------------------------------------------------------------------+
int OnInit()
{
   if(StringFind(Symbol(), "XAU") < 0 && StringFind(Symbol(), "GOLD") < 0)
      Print("AMARAN: chart ini bukan gold (", Symbol(), ")");
   if(SwingLen < 1 || MinRR <= 0 || DefaultRR < MinRR || MaxRR < DefaultRR || MaxAgeBars < 1)
   {
      Print("Setting strategi tidak sah");
      return(INIT_PARAMETERS_INCORRECT);
   }
   for(int i = 0; i < NTF; i++) { g[i].ready = false; g[i].s.on = false; gRetry[i] = 0; }
   gFirst = true; gLastTick = TimeLocal(); gLastOk = TimeLocal();
   ChartSetInteger(0, CHART_FOREGROUND, false);          // panel di depan candle
   if(GlobalVariableCheck("GT_off")) gOff = (int)GlobalVariableGet("GT_off");
   EventSetTimer(5);
   return(INIT_SUCCEEDED);
}

void OnDeinit(const int reason) { EventKillTimer(); Comment(""); ObjectsDeleteAll(0, "GT_"); }

void OnTick()
{
   gLastTick = TimeLocal();
   if(!IsTesting())
   {
      // Tick baru sampai: beza masa broker dengan UTC, bundar ke 30 minit
      gOff = (int)MathRound((double)(TimeCurrent() - TimeGMT()) / 1800.0) * 1800;
      GlobalVariableSet("GT_off", gOff);
   }
   if(TimeCurrent() - gLastRun >= 5) Run();
}

void OnTimer() { Run(); }

void Run()
{
   gLastRun = TimeCurrent();
   for(int i = 0; i < NTF; i++) Analyze(i);
   for(int j = 0; j < NTF; j++) ScoreSetup(j);
   StartDay();
   CheckAuto();
   ManagePending();
   if(gAuto == 1)
      for(int k = 0; k < NTF; k++) TryOrder(k);
   Notify();
   Draw();
   // Hantar data paling akhir supaya rangkaian perlahan tidak menahan order
   if(!IsTesting() && TimeLocal() - gLastPush >= MathMax(60, PushSeconds))
   {
      gLastPush = TimeLocal();
      Push();
      Draw();
   }
}

//+------------------------------------------------------------------+
//| STRUKTUR                                                         |
//+------------------------------------------------------------------+
int MarkKind(int idx)
{
   if(idx < 2) return(stp[idx] > 0 ? 2 : 3);
   if(stp[idx] > 0) return(sp[idx] > sp[idx-2] ? 1 : 2);
   return(sp[idx] > sp[idx-2] ? 3 : 4);
}

// Tambah swing dan kekalkan turutan high-low-high-low. true jika disimpan.
bool AddSwing(int bar, double price, int type)
{
   if(ns > 0 && stp[ns-1] == type)
   {
      if((type > 0 && price <= sp[ns-1]) || (type < 0 && price >= sp[ns-1])) return(false);
      sp[ns-1] = price; sb[ns-1] = bar;
      return(true);
   }
   if(ns >= MAXSW) return(false);
   sp[ns] = price; sb[ns] = bar; stp[ns] = type; ns++;
   return(true);
}

bool IsPivot(int c, int type)
{
   for(int k = 1; k <= SwingLen; k++)
   {
      if(type > 0 && (r[c-k].high >= r[c].high || r[c+k].high > r[c].high)) return(false);
      if(type < 0 && (r[c-k].low  <= r[c].low  || r[c+k].low  < r[c].low))  return(false);
   }
   return(true);
}

void AddEvent(int i, datetime t, double p, int dir, bool mss)
{
   if(g[i].nev == 4)
   {
      for(int k = 0; k < 3; k++) g[i].ev[k] = g[i].ev[k+1];
      g[i].nev = 3;
   }
   int n = g[i].nev;
   g[i].ev[n].t = t; g[i].ev[n].p = p; g[i].ev[n].dir = dir; g[i].ev[n].mss = mss;
   g[i].nev = n + 1;
}

void MakeSetup(int i, int dir, int from, int b, double atr)
{
   if(g[i].s.on && g[i].s.state == 1 && g[i].s.dir == dir) return;  // trade masih berjalan
   g[i].s.on = false;

   // Hujung kaki yang memecahkan struktur
   int m = from;
   for(int k = from; k <= b; k++)
      if((dir > 0 && r[k].low < r[m].low) || (dir < 0 && r[k].high > r[m].high)) m = k;
   double ext = dir > 0 ? r[m].low : r[m].high;

   // FVG terbesar dalam kaki itu
   double hi = 0, lo = 0, best = 0.15 * atr;
   int zb = -1;
   for(int j = MathMax(m, 1); j + 1 <= b; j++)
   {
      double top = dir > 0 ? r[j+1].low  : r[j-1].low;
      double bot = dir > 0 ? r[j-1].high : r[j+1].high;
      if(top - bot > best) { best = top - bot; hi = top; lo = bot; zb = j; }
   }
   bool fvg = zb >= 0;
   if(!fvg)
   {
      // Tiada FVG: guna order block, candle lawan terakhir di hujung kaki
      for(int q = MathMin(m + 1, b - 1); q >= MathMax(0, m - 5); q--)
         if((r[q].close - r[q].open) * dir < 0) { hi = r[q].high; lo = r[q].low; zb = q; break; }
      if(zb < 0) return;
   }

   double entry = dir > 0 ? hi : lo;
   double sl    = ext - dir * 0.10 * atr;
   double risk  = (entry - sl) * dir;
   if(risk < 0.30 * atr) return;                        // SL terlalu ketat
   if((r[b].close - entry) * dir <= 0) return;          // harga sudah melepasi zon

   // TP: liquidity terdekat (swing lama) yang beri RR mencukupi
   double tp = 0;
   for(int w = 0; w < ns; w++)
   {
      if(stp[w] != dir) continue;
      double d = (sp[w] - entry) * dir;
      if(d < MinRR * risk || d > MaxRR * risk) continue;
      if((sp[w] - r[b].close) * dir <= 0) continue;
      if(tp == 0 || (sp[w] - tp) * dir < 0) tp = sp[w];
   }
   if(tp == 0) tp = entry + dir * DefaultRR * risk;
   if((tp - r[b].close) * dir <= 0) return;

   double far = dir > 0 ? r[b].high : r[b].low;
   g[i].s.on = true;    g[i].s.dir = dir;     g[i].s.state = 0;
   g[i].s.bar = b;      g[i].s.time = r[b].time;
   g[i].s.entry = NormalizeDouble(entry, Digits);
   g[i].s.sl    = NormalizeDouble(sl, Digits);
   g[i].s.tp    = NormalizeDouble(tp, Digits);
   g[i].s.rr    = (tp - entry) * dir / risk;
   g[i].s.zhi = hi;     g[i].s.zlo = lo;      g[i].s.ztime = r[zb].time;
   g[i].s.fvg = fvg;
   g[i].s.disc = (entry - (ext + far) / 2) * dir <= 0;
   g[i].s.disp = MathAbs(r[b].close - r[b].open) >= atr;
}

void TrackSetup(int i, int b)
{
   int dir = g[i].s.dir;
   bool atEntry = dir > 0 ? r[b].low  <= g[i].s.entry : r[b].high >= g[i].s.entry;
   bool atSL    = dir > 0 ? r[b].low  <= g[i].s.sl    : r[b].high >= g[i].s.sl;
   bool atTP    = dir > 0 ? r[b].high >= g[i].s.tp    : r[b].low  <= g[i].s.tp;
   if(g[i].s.state == 0)
   {
      if(atEntry) { if(atSL) g[i].s.on = false; else g[i].s.state = 1; }
      else if(atTP || b - g[i].s.bar >= MaxAgeBars) g[i].s.on = false;
   }
   else if(atSL || atTP) g[i].s.on = false;
}

void Analyze(int i)
{
   g[i].ready = false; g[i].s.on = false; g[i].trend = 0; g[i].nev = 0; g[i].nm = 0;
   ArraySetAsSeries(r, false);
   int n = CopyRates(Symbol(), TFS[i], 0, NBARS + 1, r);
   if(n < NOUT) return;                                 // sejarah belum dimuat turun
   int closed = n - 1;                                  // bar terakhir belum tutup
   ns = 0;
   double atr = 0, e9 = r[0].close, e21 = r[0].close;
   double hp = 0, lp = 0; int hb = -1, lb = -1; bool hOpen = false, lOpen = false;

   for(int b = 0; b < closed; b++)
   {
      double tr = r[b].high - r[b].low;
      if(b > 0) tr = MathMax(tr, MathMax(MathAbs(r[b].high - r[b-1].close), MathAbs(r[b].low - r[b-1].close)));
      atr = b == 0 ? tr : atr + (tr - atr) / 14.0;
      e9  += (r[b].close - e9)  * 2.0 / 10.0;
      e21 += (r[b].close - e21) * 2.0 / 22.0;

      if(g[i].s.on) TrackSetup(i, b);

      int c = b - SwingLen;
      if(c >= SwingLen)
      {
         if(IsPivot(c, 1)  && AddSwing(c, r[c].high, 1))  { hp = r[c].high; hb = c; hOpen = true; }
         if(IsPivot(c, -1) && AddSwing(c, r[c].low, -1))  { lp = r[c].low;  lb = c; lOpen = true; }
      }
      if(hOpen && r[b].close > hp)
      {
         hOpen = false;
         AddEvent(i, r[b].time, hp, 1, g[i].trend < 0);
         g[i].trend = 1;
         MakeSetup(i, 1, hb, b, atr);
      }
      else if(lOpen && r[b].close < lp)
      {
         lOpen = false;
         AddEvent(i, r[b].time, lp, -1, g[i].trend > 0);
         g[i].trend = -1;
         MakeSetup(i, -1, lb, b, atr);
      }
   }
   g[i].e9 = e9; g[i].e21 = e21; g[i].close = r[closed-1].close;
   if(g[i].s.on) g[i].s.age = closed - 1 - g[i].s.bar;
   int first = MathMax(0, ns - 10);
   for(int w = first; w < ns; w++)
   {
      int x = w - first;
      g[i].m[x].t = r[sb[w]].time; g[i].m[x].p = sp[w]; g[i].m[x].k = MarkKind(w);
      g[i].nm = x + 1;
   }
   g[i].ready = true;
}

// 8 semakan. Bit disimpan supaya page boleh tunjuk yang mana lulus.
void ScoreSetup(int i)
{
   if(!g[i].s.on) return;
   int d = g[i].s.dir, bits = 0, score = 0;
   int up = i > 1 ? 1 : 0;                               // H1 ke bawah ikut H4, H4 ikut D1
   bool htf = i == 0 || (g[up].ready && g[up].trend == d);
   bool c[8];
   c[0] = htf;
   c[1] = g[0].ready && g[0].trend == d;
   c[2] = (g[i].e9 - g[i].e21) * d > 0;
   c[3] = (g[i].close - g[i].e21) * d > 0;
   c[4] = g[i].s.fvg;
   c[5] = g[i].s.disc;
   c[6] = g[i].s.disp;
   c[7] = g[i].s.rr >= 3.0 - 0.0001;
   for(int k = 0; k < 8; k++) if(c[k]) { score++; bits += 1 << k; }
   g[i].s.score = score; g[i].s.checks = bits;
   g[i].s.ok = htf && score >= MinScore;
}

//+------------------------------------------------------------------+
//| AUTO TRADING                                                     |
//+------------------------------------------------------------------+
string Key(string name) { return("GT_" + IntegerToString(AccountNumber()) + "_" + Symbol() + "_" + name); }

int TfOfOrder()
{
   if(OrderSymbol() != Symbol()) return(-1);
   int i = OrderMagicNumber() - MagicBase;
   if(i < 0 || i >= NTF) return(-1);
   return(i);
}

int CountOurs(int tf)
{
   int c = 0;
   for(int k = OrdersTotal() - 1; k >= 0; k--)
   {
      if(!OrderSelect(k, SELECT_BY_POS, MODE_TRADES)) continue;
      int i = TfOfOrder();
      if(i >= 0 && (tf < 0 || i == tf)) c++;
   }
   return(c);
}

// Kira dari ekuiti keseluruhan akaun; deposit/withdraw pada hari itu turut dikira.
void StartDay()
{
   double day = MathFloor((double)TimeCurrent() / 86400.0);
   if(!GlobalVariableCheck(Key("day")) || GlobalVariableGet(Key("day")) != day)
   {
      GlobalVariableSet(Key("day"), day);
      GlobalVariableSet(Key("eq"), AccountEquity());
      GlobalVariableSet(Key("stop"), 0);
   }
}

bool DailyLossHit()
{
   double start = GlobalVariableGet(Key("eq"));
   if(start > 0 && (start - AccountEquity()) / start * 100.0 >= MaxDailyLossPct)
      GlobalVariableSet(Key("stop"), 1);                 // kekal berhenti sampai esok
   return(GlobalVariableGet(Key("stop")) == 1);
}

void CheckAuto()
{
   gAuto = 0;
   if(!AutoTrade)                       { gMsg = "Dimatikan"; return; }
   if(!IsDemo() && !AllowRealAccount)   { gMsg = "Akaun real dikunci"; return; }
   if(RiskPercent <= 0 || MaxPositions <= 0 || MaxDailyLossPct <= 0)
                                        { gMsg = "Isi RiskPercent, MaxPositions dan MaxDailyLossPct"; return; }
   if(RiskPercent > 5)                  { gMsg = "RiskPercent melebihi 5%, dikunci"; return; }
   if(DailyLossHit())                   { gMsg = "Had rugi harian dicapai, sambung esok"; return; }
   if(!IsTradeAllowed())                { gMsg = "Butang AutoTrading MT4 dimatikan atau sibuk"; return; }
   gAuto = 1; gMsg = "Aktif";
}

// Padam limit order yang setupnya sudah tamat, atau bila auto trading berhenti.
void ManagePending()
{
   if(!IsTradeAllowed()) return;
   for(int k = OrdersTotal() - 1; k >= 0; k--)
   {
      if(!OrderSelect(k, SELECT_BY_POS, MODE_TRADES)) continue;
      int i = TfOfOrder();
      if(i < 0 || (OrderType() != OP_BUYLIMIT && OrderType() != OP_SELLLIMIT)) continue;
      bool keep = gAuto == 1;
      if(keep && g[i].ready)
         keep = g[i].s.on && g[i].s.state == 0 && g[i].s.ok
                && GlobalVariableGet(Key(NAMES[i])) == (double)g[i].s.time;
      if(!keep && !OrderDelete(OrderTicket()))
         Print("Gagal padam order ", OrderTicket(), " ralat ", GetLastError());
   }
}

bool TfEnabled(int i)
{
   if(i == 0) return(TradeD1);
   if(i == 1) return(TradeH4);
   if(i == 2) return(TradeH1);
   if(i == 3) return(TradeM30);
   if(i == 4) return(TradeM15);
   return(TradeM5);
}

double CalcLot(double dist)
{
   double tv = MarketInfo(Symbol(), MODE_TICKVALUE), ts = MarketInfo(Symbol(), MODE_TICKSIZE);
   double step = MarketInfo(Symbol(), MODE_LOTSTEP), mn = MarketInfo(Symbol(), MODE_MINLOT);
   if(tv <= 0 || ts <= 0 || step <= 0 || dist <= 0) return(0);
   double lot = AccountBalance() * RiskPercent / 100.0 / (dist / ts * tv);
   lot = MathMin(lot, MathMin(MaxLot, MarketInfo(Symbol(), MODE_MAXLOT)));
   lot = MathFloor(lot / step + 0.0000001) * step;       // sentiasa bundar ke bawah
   if(lot < mn - 0.0000001) return(0);                   // jangan paksa lot minimum
   return(NormalizeDouble(lot, 2));
}

void TryOrder(int i)
{
   if(!TfEnabled(i) || !g[i].ready || !g[i].s.on || !g[i].s.ok || g[i].s.state != 0) return;
   if(GlobalVariableCheck(Key(NAMES[i])) && GlobalVariableGet(Key(NAMES[i])) == (double)g[i].s.time) return;
   if(TimeCurrent() < gRetry[i]) return;
   if(CountOurs(i) > 0 || CountOurs(-1) >= MaxPositions) return;
   RefreshRates();
   if(Ask - Bid > MaxSpread) return;

   int    dir  = g[i].s.dir;
   double gap  = MarketInfo(Symbol(), MODE_STOPLEVEL) * Point;
   double now  = dir > 0 ? Ask : Bid;
   if((now - g[i].s.entry) * dir <= gap) return;         // harga sudah di zon atau terlalu dekat
   if(MathAbs(g[i].s.entry - g[i].s.sl) <= gap) return;

   gRetry[i] = TimeCurrent() + 60;
   double lot = CalcLot(MathAbs(g[i].s.entry - g[i].s.sl));
   if(lot <= 0) { gMsg = "Aktif, tetapi lot minimum melebihi risiko " + NAMES[i]; return; }
   int type = dir > 0 ? OP_BUYLIMIT : OP_SELLLIMIT;
   int side = dir > 0 ? OP_BUY : OP_SELL;
   if(AccountFreeMarginCheck(Symbol(), side, lot) <= 0) { gMsg = "Aktif, tetapi margin tidak cukup"; return; }

   datetime expiry = g[i].s.time + (MaxAgeBars + 1) * TFS[i] * 60;
   if(expiry < TimeCurrent() + 900) expiry = TimeCurrent() + 900;
   string note = "GT " + NAMES[i];
   int ticket = OrderSend(Symbol(), type, lot, g[i].s.entry, 0, g[i].s.sl, g[i].s.tp, note, MagicBase + i, expiry, clrNONE);
   int err = ticket < 0 ? GetLastError() : 0;
   if(ticket < 0 && err == 147)                          // broker tidak terima tarikh luput
   {
      ticket = OrderSend(Symbol(), type, lot, g[i].s.entry, 0, g[i].s.sl, g[i].s.tp, note, MagicBase + i, 0, clrNONE);
      err = ticket < 0 ? GetLastError() : 0;
   }
   if(ticket < 0) { Print("OrderSend gagal ", NAMES[i], " ralat ", err); return; }
   GlobalVariableSet(Key(NAMES[i]), (double)g[i].s.time);
   Print("Order ", NAMES[i], " tiket ", ticket, " lot ", lot);
   if(PhoneAlert && !IsTesting()) SendNotification("Gold: limit order " + NAMES[i] + " diletak, entry " + N(g[i].s.entry));
}

//+------------------------------------------------------------------+
//| PANEL DAN AMARAN                                                 |
//+------------------------------------------------------------------+
string Side(int dir) { if(dir > 0) return("BUY"); return("SELL"); }
string Pad(string s, int n) { while(StringLen(s) < n) s += " "; return(s); }
int    SideColor(int dir) { if(dir > 0) return(C_BUY); if(dir < 0) return(C_SELL); return(C_DIM); }

// Sama dengan arah pada page: 1 buy, -1 sell, 0 tiada
int Verdict(string &word, string &why)
{
   int up = 0, down = 0;
   string names = "";
   for(int i = 0; i < NTF; i++)
   {
      if(!g[i].ready || !g[i].s.on || !g[i].s.ok) continue;
      if(g[i].s.dir > 0) up++; else down++;
      if(names != "") names += " ";
      names += NAMES[i];
   }
   if(!IsConnected() || TimeLocal() - gLastTick > 900)
      { word = "TIADA HARGA"; why = "Pasaran tutup atau MT4 terputus"; return(0); }
   if(up + down == 0)     { word = "TUNGGU"; why = "Tiada setup yang lulus penapis"; return(0); }
   if(up > 0 && down > 0) { word = "CAMPUR"; why = "Arah bercanggah: " + names; return(0); }
   why = "Setup lulus: " + names;
   if(up > 0) { word = "BUY"; return(1); }
   word = "SELL";
   return(-1);
}

void Notify()
{
   for(int i = 0; i < NTF; i++)
   {
      if(!g[i].ready || !g[i].s.on || !g[i].s.ok || g[i].s.state != 0 || gSeen[i] == g[i].s.time) continue;
      gSeen[i] = g[i].s.time;
      if(gFirst || IsTesting()) continue;                // jangan bising semasa mula
      string msg = "Gold " + NAMES[i] + " " + Side(g[i].s.dir) + " limit " + N(g[i].s.entry)
                 + ", SL " + N(g[i].s.sl) + ", TP " + N(g[i].s.tp);
      if(PopupAlert) Alert(msg);
      if(PhoneAlert) SendNotification(msg);
   }
   gFirst = false;
}

void Text(string id, int x, int y, string s, int size, int clr)
{
   string name = "GT_" + id;
   if(ObjectFind(0, name) < 0)
   {
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
   }
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, size);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   if(s == "") s = " ";                                  // label kosong dipapar sebagai "Label"
   ObjectSetString(0, name, OBJPROP_TEXT, s);
}

void Line(string id, bool show, double price, int clr, int style)
{
   string name = "GT_" + id;
   if(!show) { ObjectDelete(0, name); return; }
   if(ObjectFind(0, name) < 0)
   {
      ObjectCreate(0, name, OBJ_HLINE, 0, 0, price);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetInteger(0, name, OBJPROP_BACK, true);
   }
   ObjectSetDouble(0, name, OBJPROP_PRICE, price);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_STYLE, style);
}

string OrdersText()
{
   int open = 0, wait = 0;
   double sum = 0;
   for(int k = OrdersTotal() - 1; k >= 0; k--)
   {
      if(!OrderSelect(k, SELECT_BY_POS, MODE_TRADES) || TfOfOrder() < 0) continue;
      if(OrderType() != OP_BUY && OrderType() != OP_SELL) { wait++; continue; }
      open++;
      double risk = MathAbs(OrderOpenPrice() - OrderStopLoss());
      if(OrderStopLoss() <= 0 || risk <= 0) continue;
      if(OrderType() == OP_BUY) sum += (Bid - OrderOpenPrice()) / risk;
      else                      sum += (OrderOpenPrice() - Ask) / risk;
   }
   string s = IntegerToString(open) + " terbuka, " + IntegerToString(wait) + " menunggu";
   if(open > 0) s += ", terapung " + DoubleToString(sum, 2) + "R";
   return(s);
}

void Draw()
{
   if(IsTesting() && !IsVisualMode()) return;
   int best = gSel;
   if(best < 0)                                          // automatik: setup lulus, timeframe paling besar
      for(int a = NTF - 1; a >= 0; a--) if(g[a].ready && g[a].s.on && g[a].s.ok) best = a;
   bool has = ShowLines && best >= 0 && g[best].ready && g[best].s.on;
   int style = STYLE_DOT;
   if(has && g[best].s.ok) style = STYLE_SOLID;
   double e = 0, sl = 0, tp = 0;
   if(has) { e = g[best].s.entry; sl = g[best].s.sl; tp = g[best].s.tp; }
   Line("lineE", has, e, C_GOLD, style);
   Line("lineS", has, sl, C_SELL, style);
   Line("lineT", has, tp, C_BUY, style);
   if(!ShowPanel) { ChartRedraw(); return; }

   int f = (int)MathMax(8, MathMin(16, PanelFont));
   uint cw = 0, ch = 0;                                  // saiz huruf sebenar, ikut DPI skrin
   TextSetFont("Consolas", -f * 10);
   TextGetSize("0", cw, ch);
   int w = (int)cw, h = (int)ch;
   if(w < 3 || h < 6) { w = f * 3 / 4; h = f * 8 / 5; }
   int rowH = h + h / 3, x0 = 10, y0 = 24, pad = w + w / 2;
   int x = x0 + pad, y = y0 + h / 2;

   if(ObjectFind(0, "GT_bg") < 0)
   {
      ObjectCreate(0, "GT_bg", OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, "GT_bg", OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, "GT_bg", OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, "GT_bg", OBJPROP_BGCOLOR, C_BG);
      ObjectSetInteger(0, "GT_bg", OBJPROP_COLOR, C_LINE);
      ObjectSetInteger(0, "GT_bg", OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, "GT_bg", OBJPROP_HIDDEN, true);
   }
   ObjectSetInteger(0, "GT_bg", OBJPROP_XDISTANCE, x0);
   ObjectSetInteger(0, "GT_bg", OBJPROP_YDISTANCE, y0);
   ObjectSetInteger(0, "GT_bg", OBJPROP_XSIZE, 58 * w + 2 * pad);

   string word = "", why = "";
   int dir = Verdict(word, why);
   string head = "GOLD TRACKER ";
   head += VER;
   head += "  [klik: kecil/besar]";
   string acc = "AKAUN DEMO";
   if(!IsDemo()) acc = "AKAUN REAL";
   Text("title", x, y, Pad(head, 48) + acc, f, C_GOLD);
   y += rowH + h / 4;
   int vc = C_INK;
   if(dir != 0) vc = SideColor(dir);
   Text("word", x, y, word, f * 2, vc);
   y += 2 * h + h / 2;
   Text("why", x, y, why, f, C_INK);
   y += rowH;
   Text("px", x, y, "Bid " + N(Bid) + "   Spread " + N(Ask - Bid), f, C_DIM);
   y += rowH;
   if(gMini)
   {
      ObjectsDeleteAll(0, "GT_r_");
      ObjectSetInteger(0, "GT_bg", OBJPROP_YSIZE, y - y0 + h / 3);
      ChartRedraw();
      return;
   }

   y += h / 3;
   Text("r_head", x, y, "  TF   TREND    SETUP  ENTRY    SL       TP       RR   SKOR", f, C_DIM);
   y += rowH;
   for(int i = 0; i < NTF; i++)
   {
      string s = "  ";
      if(i == best) s = "> ";
      s += Pad(NAMES[i], 5);
      int c = C_DIM;
      if(!g[i].ready) s += "memuatkan sejarah harga";
      else
      {
         string tr = "NEUTRAL";
         if(g[i].trend > 0) tr = "NAIK";
         if(g[i].trend < 0) tr = "TURUN";
         s += Pad(tr, 9);
         if(!g[i].s.on) s += "-";
         else
         {
            s += Pad(Side(g[i].s.dir), 7) + Pad(N(g[i].s.entry), 9) + Pad(N(g[i].s.sl), 9) + Pad(N(g[i].s.tp), 9)
               + Pad(DoubleToString(g[i].s.rr, 1), 5) + IntegerToString(g[i].s.score) + "/8";
            if(g[i].s.ok) c = SideColor(g[i].s.dir);
         }
      }
      Text("r_tf" + IntegerToString(i), x, y, s, f, c);
      y += rowH;
   }

   y += h / 3;
   int ac = C_GOLD;
   if(gAuto == 1) ac = C_BUY;
   Text("r_auto", x, y, StringSubstr("AUTO      " + gMsg, 0, 60), f, ac);
   y += rowH;
   Text("r_ord", x, y, "ORDER     " + OrdersText(), f, C_INK);
   y += rowH;
   double start = GlobalVariableGet(Key("eq")), pct = 0;
   if(start > 0) pct = (AccountEquity() / start - 1) * 100;
   string day = "HARI INI  ";
   if(pct >= 0) day += "+";
   day += N(pct) + "% ekuiti akaun";
   if(MaxDailyLossPct > 0) day += "  (had -" + N(MaxDailyLossPct) + "%)";
   int dc = C_BUY;
   if(pct < 0) dc = C_SELL;
   Text("r_day", x, y, day, f, dc);
   y += rowH;
   int ago = (int)(TimeLocal() - gLastOk), gc = C_BUY;
   string net = "GITHUB    " + gPushMsg;
   if(StringFind(gPushMsg, "OK") == 0) net += "  (" + IntegerToString(ago) + " saat lalu)";
   else gc = C_SELL;
   Text("r_net", x, y, StringSubstr(net, 0, 60), f, gc);
   y += rowH;
   Text("r_hint", x, y, "Klik baris timeframe untuk tunjuk garisan entry, SL dan TP", f, C_DIM);
   y += rowH;
   ObjectSetInteger(0, "GT_bg", OBJPROP_YSIZE, y - y0 + h / 3);
   ChartRedraw();
}

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id != CHARTEVENT_OBJECT_CLICK) return;
   if(sparam == "GT_title") { gMini = !gMini; Draw(); return; }
   if(StringFind(sparam, "GT_r_tf") != 0) return;
   int i = (int)StringToInteger(StringSubstr(sparam, 7, 1));
   if(i < 0 || i >= NTF) return;
   if(gSel == i) gSel = -1; else gSel = i;               // klik sekali lagi: kembali automatik
   Draw();
}

//+------------------------------------------------------------------+
//| JSON (tiada nombor akaun, baki atau lot)                         |
//+------------------------------------------------------------------+
string N(double v)     { return(DoubleToString(v, 2)); }
string U(datetime t)   { return(IntegerToString((long)t - gOff)); }
string B(bool v)       { if(v) return("true"); return("false"); }
string KindName(int k) { if(k == 1) return("HH"); if(k == 2) return("LH"); if(k == 3) return("HL"); return("LL"); }

string OrdersJson(int mode)
{
   string o = "";
   int count = 0;
   int total = mode == MODE_TRADES ? OrdersTotal() : OrdersHistoryTotal();
   for(int k = total - 1; k >= 0 && count < 20; k--)
   {
      if(!OrderSelect(k, SELECT_BY_POS, mode)) continue;
      int i = TfOfOrder();
      if(i < 0) continue;
      int  type = OrderType();
      bool open = type == OP_BUY || type == OP_SELL;
      if(mode == MODE_HISTORY && !open) continue;        // limit yang dibatalkan
      int dir = (type == OP_BUY || type == OP_BUYLIMIT) ? 1 : -1;
      double risk = MathAbs(OrderOpenPrice() - OrderStopLoss());
      double px = mode == MODE_HISTORY ? OrderClosePrice() : (dir > 0 ? Bid : Ask);
      double R = (open && OrderStopLoss() > 0 && risk > 0) ? (px - OrderOpenPrice()) * dir / risk : 0;
      datetime t = mode == MODE_HISTORY ? OrderCloseTime() : OrderOpenTime();
      if(count > 0) o += ",";
      o += "{\"tf\":\"" + NAMES[i] + "\",\"dir\":" + IntegerToString(dir) + ",\"open\":" + B(open)
         + ",\"entry\":" + N(OrderOpenPrice()) + ",\"sl\":" + N(OrderStopLoss()) + ",\"tp\":" + N(OrderTakeProfit())
         + ",\"r\":" + N(R) + ",\"t\":" + U(t) + "}";
      count++;
   }
   return("[" + o + "]");
}

string TfJson(int i)
{
   string o = "{\"tf\":\"" + NAMES[i] + "\",\"min\":" + IntegerToString(TFS[i]) + ",\"ready\":" + B(g[i].ready);
   if(!g[i].ready) return(o + "}");
   o += ",\"trend\":" + IntegerToString(g[i].trend) + ",\"setup\":";
   if(g[i].s.on)
      o += "{\"dir\":" + IntegerToString(g[i].s.dir) + ",\"state\":" + IntegerToString(g[i].s.state)
         + ",\"t\":" + U(g[i].s.time) + ",\"entry\":" + N(g[i].s.entry) + ",\"sl\":" + N(g[i].s.sl)
         + ",\"tp\":" + N(g[i].s.tp) + ",\"rr\":" + N(g[i].s.rr) + ",\"age\":" + IntegerToString(g[i].s.age)
         + ",\"score\":" + IntegerToString(g[i].s.score) + ",\"checks\":" + IntegerToString(g[i].s.checks)
         + ",\"ok\":" + B(g[i].s.ok) + ",\"fvg\":" + B(g[i].s.fvg) + ",\"zhi\":" + N(g[i].s.zhi)
         + ",\"zlo\":" + N(g[i].s.zlo) + ",\"zt\":" + U(g[i].s.ztime) + "}";
   else o += "null";
   o += ",\"swings\":[";
   for(int k = 0; k < g[i].nm; k++)
   {
      if(k > 0) o += ",";
      o += "[" + U(g[i].m[k].t) + "," + N(g[i].m[k].p) + ",\"" + KindName(g[i].m[k].k) + "\"]";
   }
   o += "],\"events\":[";
   for(int e = 0; e < g[i].nev; e++)
   {
      if(e > 0) o += ",";
      string nm = "BOS";
      if(g[i].ev[e].mss) nm = "MSS";
      o += "[" + U(g[i].ev[e].t) + "," + N(g[i].ev[e].p) + "," + IntegerToString(g[i].ev[e].dir) + ",\"" + nm + "\"]";
   }
   o += "],\"bars\":[";
   ArraySetAsSeries(r, false);
   int n = CopyRates(Symbol(), TFS[i], 0, NOUT, r);
   for(int b = 0; b < n; b++)
   {
      if(b > 0) o += ",";
      o += "[" + U(r[b].time) + "," + N(r[b].open) + "," + N(r[b].high) + "," + N(r[b].low) + "," + N(r[b].close) + "]";
   }
   return(o + "]}");
}

string StateJson()
{
   RefreshRates();
   string mode = "DEMO";
   if(!IsDemo()) mode = "REAL";
   double prev = iClose(Symbol(), PERIOD_D1, 1);
   double chg = prev > 0 ? (Bid / prev - 1) * 100 : 0;
   string o = "{\"v\":1,\"sym\":\"XAUUSD\",\"updated\":" + IntegerToString((long)TimeGMT())
      + ",\"tick\":" + U(TimeCurrent()) + ",\"mode\":\"" + mode + "\",\"auto\":" + B(gAuto == 1)
      + ",\"msg\":\"" + gMsg + "\",\"bid\":" + N(Bid) + ",\"spread\":" + N(Ask - Bid) + ",\"chg\":" + N(chg)
      + ",\"maxAge\":" + IntegerToString(MaxAgeBars) + ",\"minScore\":" + IntegerToString(MinScore)
      + ",\"orders\":" + OrdersJson(MODE_TRADES) + ",\"history\":" + OrdersJson(MODE_HISTORY) + ",\"tfs\":[";
   for(int i = 0; i < NTF; i++)
   {
      if(i > 0) o += ",";
      o += TfJson(i);
   }
   return(o + "]}");
}

//+------------------------------------------------------------------+
//| GITHUB: branch "data" sentiasa ada satu commit sahaja            |
//+------------------------------------------------------------------+
int Http(string path, string body, string &reply)
{
   char data[], res[];
   string rh = "";
   int len = StringToCharArray(body, data, 0, WHOLE_ARRAY, CP_UTF8);
   if(len > 0) ArrayResize(data, len - 1);               // buang null di hujung
   string head = "Authorization: Bearer " + GitHubToken + "\r\nAccept: application/vnd.github+json\r\n"
               + "User-Agent: gold-tracker\r\nContent-Type: application/json\r\n";
   ResetLastError();
   int code = WebRequest("POST", "https://api.github.com" + path, head, 5000, data, res, rh);
   reply = CharArrayToString(res, 0, WHOLE_ARRAY, CP_UTF8);
   if(code < 0) Print("WebRequest gagal, ralat ", GetLastError(), ". Benarkan https://api.github.com dalam Options.");
   else if(code != 200 && code != 201) Print("GitHub ", path, " ", code, ": ", StringSubstr(reply, 0, 200));
   return(code);
}

// Nilai teks pertama bagi satu medan JSON
string Field(string reply, string name)
{
   int p = StringFind(reply, "\"" + name + "\"");
   if(p < 0) return("");
   p = StringFind(reply, ":", p);
   if(p < 0) return("");
   int q = StringFind(reply, "\"", p);
   if(q < 0) return("");
   int e = StringFind(reply, "\"", q + 1);
   if(e < 0) return("");
   return(StringSubstr(reply, q + 1, e - q - 1));
}

// ID branch "data" untuk GraphQL. Kosong jika branch belum wujud.
string FindRef()
{
   string reply = "";
   int slash = StringFind(GitHubRepo, "/");
   if(slash < 1) return("");
   string q = "{\"query\":\"query{repository(owner:\\\"" + StringSubstr(GitHubRepo, 0, slash)
            + "\\\",name:\\\"" + StringSubstr(GitHubRepo, slash + 1, StringLen(GitHubRepo) - slash - 1)
            + "\\\"){ref(qualifiedName:\\\"refs/heads/data\\\"){id}}}\"}";
   if(Http("/graphql", q, reply) != 200) return("");
   return(Field(reply, "id"));
}

void Push()
{
   if(GitHubRepo == "" || GitHubToken == "") { gPushMsg = "Isi GitHubRepo dan GitHubToken"; return; }
   string js = StateJson(), reply = "";
   StringReplace(js, "\\", "\\\\");
   StringReplace(js, "\"", "\\\"");
   string repo = "/repos/" + GitHubRepo;
   int code = Http(repo + "/git/trees",
      "{\"tree\":[{\"path\":\"state.json\",\"mode\":\"100644\",\"type\":\"blob\",\"content\":\"" + js + "\"}]}", reply);
   if(code != 201) { gPushMsg = "Gagal (tree " + IntegerToString(code) + ")"; return; }
   code = Http(repo + "/git/commits", "{\"message\":\"state\",\"tree\":\"" + Field(reply, "sha") + "\",\"parents\":[]}", reply);
   if(code != 201) { gPushMsg = "Gagal (commit " + IntegerToString(code) + ")"; return; }
   string sha = Field(reply, "sha");

   // Semua permintaan guna POST: PATCH tidak sampai dari MT4
   if(gRefId == "") gRefId = FindRef();
   bool ok = false;
   if(gRefId == "")
   {
      code = Http(repo + "/git/refs", "{\"ref\":\"refs/heads/data\",\"sha\":\"" + sha + "\"}", reply);
      ok = code == 201;
   }
   else
   {
      code = Http("/graphql", "{\"query\":\"mutation{updateRef(input:{refId:\\\"" + gRefId + "\\\",oid:\\\"" + sha
         + "\\\",force:true}){ref{name}}}\"}", reply);
      ok = code == 200 && StringFind(reply, "\"errors\"") < 0;
      if(!ok) { gRefId = ""; Print("updateRef: ", StringSubstr(reply, 0, 200)); }
   }
   if(ok) gLastOk = TimeLocal();
   if(ok) gPushMsg = "OK " + TimeToString(TimeLocal(), TIME_SECONDS);
   else   gPushMsg = "Gagal (ref " + IntegerToString(code) + ")";
}
//+------------------------------------------------------------------+
