local M = {}

local BASE <const> = { L = 1, M = 2, T = 3, I = 4, K = 5, N = 6, J = 7, A = 8, B = 9, ["$"] = 10 }
local PI <const> = math.pi
local IN <const> = 0.0254
local FT <const> = 0.3048
local LB <const> = 0.45359237
local GAL <const> = 3.785411784e-3
local IGAL <const> = 4.54609e-3
local G0 <const> = 9.80665

M.ZERO = "0,0,0,0,0,0,0,0,0,0"
M.ANGLE = "0,0,0,0,0,0,0,1,0,0"

local function vec(s)
  local v = { 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 }
  for b, e in s:gmatch("(%S)(%-?%d*)") do
    v[BASE[b]] = tonumber(e) or 1
  end
  return v
end
M.key = function(v) return table.concat(v, ",") end

local KINDS <const> = {
  {
    "length",
    "L",
    best = "mm cm m km|in ft mi",
    { "meter|meters, metre|metres", "m", 1, si = "k c m µ n" },
    { "inch|inches", 'in ″ " ”', IN, us = true },
    { "foot|feet", "ft ′ ' ’", FT, us = true },
    { "yard|yards", "yd", 0.9144, us = true },
    { "mile|miles", "mi", 1609.344, us = true },
    { "nautical mile|nautical miles", "nmi NM", 1852 },
    { "light-year|light-years, light year|light years, lightyear|lightyears", "ly", 9460730472580800 },
    { "astronomical unit|astronomical units", "au AU", 149597870700 },
    { "parsec|parsecs", "pc", 3.0856775814913673e16, si = "k M G" },
    { "ångström|ångströms, angstrom|angstroms", "Å", 1e-10 },
    { "micron|microns", "", 1e-6, hide = true },
    { "mil|mils, thou", "", IN / 1000, us = true },
    { "fathom|fathoms", "ftm", 1.8288, us = true },
    { "furlong|furlongs", "", 201.168, us = true },
    { "pixel|pixels", "px", IN / 96 },
    { "point|points", "", IN / 72 },
    { "pica|picas", "", IN / 6 },
    { "em|ems", "em", IN / 6, em = true },
    { "rem|rems", "rem", IN / 6, em = true },
  },
  {
    "mass",
    "M",
    best = "mg g kg t|oz lb ton",
    { "gram|grams, gramme|grammes", "g", 1e-3, si = "k m µ" },
    { "tonne|tonnes, metric ton|metric tons", "t", 1000, si = "k M G" },
    { "pound|pounds", "lb lbs", LB, us = true },
    { "ounce|ounces", "oz", LB / 16, us = true },
    { "stone|stone, stones", "st", LB * 14, us = true },
    { "ton|tons, short ton|short tons", "", LB * 2000, us = true },
    { "long ton|long tons", "", LB * 2240, us = true },
    { "grain|grains", "gr", LB / 7000, us = true },
    { "carat|carats", "ct", 2e-4 },
    { "troy ounce|troy ounces", "ozt", 0.0311034768 },
    { "dalton|daltons, atomic mass unit|atomic mass units", "Da amu", 1.66053906660e-27 },
  },
  {
    "time",
    "T",
    best = "ms s min h d y",
    { "second|seconds, sec|secs", "s", 1, si = "m µ n" },
    { "minute|minutes, min|mins", "min", 60 },
    { "hour|hours, hr|hrs", "h", 3600 },
    { "day|days", "d", 86400 },
    { "workday|workdays, working day|working days", "", 8 * 3600 },
    { "week|weeks, wk|wks", "", 604800 },
    { "fortnight|fortnights", "", 1209600 },
    { "month|months", "mo", 2629746 },
    { "year|years, yr|yrs", "y", 31556952 },
    { "decade|decades", "", 315569520 },
    { "century|centuries", "", 3155695200 },
    { "millennium|millennia", "", 31556952000 },
  },
  {
    "temperature",
    "K",
    { "kelvin|kelvins", "K", 1, si = "m" },
    { "degree Celsius|degrees Celsius, celsius, centigrade, deg c, degc", "°C ℃ C degC", 1, off = 273.15 },
    {
      "degree Fahrenheit|degrees Fahrenheit, fahrenheit, deg f, degf",
      "°F ℉ F degF",
      5 / 9,
      off = 459.67 * 5 / 9,
      us = true,
    },
    { "degree Rankine|degrees Rankine, rankine", "°R", 5 / 9, us = true },
  },
  {
    "temperature interval",
    "K",
    { "Δ°C", "Δ°C ΔC", 1, delta = true },
    { "Δ°F", "Δ°F ΔF", 5 / 9, delta = true },
    { "ΔK", "ΔK", 1, delta = true },
    { "Δ°R", "Δ°R", 5 / 9, delta = true },
  },
  {
    "angle",
    "A",
    { "radian|radians", "rad", 1, si = "m" },
    { "degree|degrees, deg|degs", "° deg", PI / 180 },
    { "gradian|gradians, gon|gons, grad|grads", "", PI / 200 },
    { "turn|turns, revolution|revolutions, rev|revs", "", 2 * PI },
    { "arcminute|arcminutes, arcmin|arcmins", "", PI / 10800 },
    { "arcsecond|arcseconds, arcsec|arcsecs", "", PI / 648000 },
  },
  {
    "data",
    "B",
    best = "B kB MB GB TB PB",
    { "bit|bits", "b bit", 1, si = "k M G", bin = "" },
    { "byte|bytes", "B", 8, si = "k M G T P", bin = "Ki Mi Gi Ti" },
  },
  {
    "data rate",
    "B T-1",
    best = "bps kbps Mbps Gbps",
    { "bit per second|bits per second", "bps", 1, si = "k M G" },
    { "byte per second|bytes per second", "B/s Bps", 8, si = "k M G" },
  },
  {
    "speed",
    "L T-1",
    best = "m/s km/h|mph",
    { "meter per second|meters per second, metre per second|metres per second", "m/s", 1 },
    { "kilometer per hour|kilometers per hour, kilometre per hour|kilometres per hour", "km/h kph kmh", 1 / 3.6 },
    { "mile per hour|miles per hour", "mph", 0.44704, us = true },
    { "knot|knots", "kn kt kts", 1852 / 3600 },
    { "foot per second|feet per second", "ft/s fps", FT, us = true },
    { "speed of light", "", 299792458 },
  },
  {
    "acceleration",
    "L T-2",
    { "meter per second squared|meters per second squared", "m/s²", 1 },
    { "standard gravity|standard gravities, gee|gees", "", G0 },
    { "foot per second squared|feet per second squared", "ft/s²", FT, us = true },
  },
  {
    "area",
    "L2",
    best = "mm² cm² m² km²|in² ft² mi²",
    { "square meter|square meters, square metre|square metres", "m²", 1 },
    { "square kilometer|square kilometers, square kilometre|square kilometres", "km²", 1e6 },
    { "square centimeter|square centimeters, square centimetre|square centimetres", "cm²", 1e-4 },
    { "square millimeter|square millimeters, square millimetre|square millimetres", "mm²", 1e-6 },
    { "hectare|hectares", "ha", 1e4 },
    { "square inch|square inches", "in² sqin", IN ^ 2, us = true },
    { "square foot|square feet", "ft² sqft", FT ^ 2, us = true },
    { "square yard|square yards", "yd² sqyd", 0.9144 ^ 2, us = true },
    { "acre|acres", "ac", 4046.8564224, us = true },
    { "square mile|square miles", "mi² sqmi", 1609.344 ^ 2, us = true },
  },
  {
    "volume",
    "L3",
    best = "mL L m³|tsp tbsp cup gal",
    { "liter|liters, litre|litres", "L l ℓ", 1e-3, si = "m c d h" },
    { "cubic meter|cubic meters, cubic metre|cubic metres", "m³", 1 },
    { "cubic centimeter|cubic centimeters, cubic centimetre|cubic centimetres", "cm³ cc", 1e-6 },
    { "cubic inch|cubic inches", "in³", IN ^ 3, us = true },
    { "cubic foot|cubic feet", "ft³ cuft", FT ^ 3, us = true },
    { "cubic yard|cubic yards", "yd³", 0.9144 ^ 3, us = true },
    { "gallon|gallons, us gallon|us gallons", "gal", GAL, us = true },
    { "quart|quarts", "qt", GAL / 4, us = true },
    { "pint|pints", "pt", GAL / 8, us = true },
    { "cup|cups", "", GAL / 16, us = true },
    { "fluid ounce|fluid ounces, fl oz, floz", "fl_oz", GAL / 128, us = true },
    { "tablespoon|tablespoons, tbsp, tbs", "tbsp", GAL / 256, us = true },
    { "teaspoon|teaspoons, tsp", "tsp", GAL / 768, us = true },
    { "imperial gallon|imperial gallons, uk gallon|uk gallons, imp gal", "", IGAL, us = true },
    { "imperial quart|imperial quarts, uk quart|uk quarts", "", IGAL / 4, us = true },
    { "imperial pint|imperial pints, uk pint|uk pints", "", IGAL / 8, us = true },
    { "imperial fluid ounce|imperial fluid ounces, uk fl oz", "", IGAL / 160, us = true },
    { "barrel|barrels", "bbl", 0.158987294928, us = true },
  },
  {
    "pressure",
    "M L-1 T-2",
    best = "Pa kPa MPa GPa|psi",
    simplify = true,
    { "pascal|pascals", "Pa", 1, si = "h k M G" },
    { "bar|bars", "bar", 1e5, si = "m" },
    { "atmosphere|atmospheres", "atm", 101325 },
    { "pound per square inch|pounds per square inch", "psi", LB * G0 / IN ^ 2, us = true },
    { "millimeter of mercury|millimeters of mercury", "mmHg", 133.322387415 },
    { "inch of mercury|inches of mercury", "inHg", 3386.389, us = true },
    { "torr|torr", "Torr torr", 101325 / 760 },
  },
  {
    "energy",
    "M L2 T-2",
    best = "J kJ MJ GJ kWh",
    simplify = true,
    { "joule|joules", "J", 1, si = "k M G" },
    { "calorie|calories", "cal", 4.184, si = "k" },
    { "watt-hour|watt-hours, watt hour|watt hours", "Wh", 3600, si = "k M G" },
    { "electronvolt|electronvolts, electron volt|electron volts", "eV", 1.602176634e-19, si = "k M G" },
    { "British thermal unit|British thermal units", "BTU Btu btu", 1055.05585262, us = true },
    { "therm|therms", "thm", 105505585.262, us = true },
    { "erg|ergs", "erg", 1e-7 },
  },
  {
    "power",
    "M L2 T-3",
    best = "mW W kW MW GW",
    simplify = true,
    { "watt|watts", "W", 1, si = "m k M G" },
    { "horsepower|horsepower", "hp", 745.69987158227022, us = true },
    { "metric horsepower|metric horsepower", "PS", 735.49875 },
  },
  {
    "torque",
    "M L2 T-2",
    { "newton meter|newton meters, newton-meter|newton-meters, newton metre|newton metres", "N·m Nm", 1 },
    {
      "pound-foot|pound-feet, pound foot|pound feet, foot-pound|foot-pounds, foot pound|foot pounds",
      "lbf·ft lbft ftlb",
      LB * G0 * FT,
      us = true,
    },
  },
  {
    "force",
    "M L T-2",
    best = "N kN|lbf",
    simplify = true,
    { "newton|newtons", "N", 1, si = "k M m" },
    { "pound-force|pounds-force, pound force|pounds force", "lbf", LB * G0, us = true },
    { "kilogram-force|kilograms-force, kilogram force|kilograms force", "kgf kp", G0 },
    { "dyne|dynes", "dyn", 1e-5 },
  },
  {
    "frequency",
    "T-1",
    best = "Hz kHz MHz GHz",
    simplify = true,
    { "hertz|hertz", "Hz", 1, si = "k M G T" },
    { "revolution per minute|revolutions per minute", "rpm RPM", 1 / 60 },
    { "beat per minute|beats per minute", "bpm BPM", 1 / 60 },
  },
  { "current", "I", { "ampere|amperes, amp|amps", "A", 1, si = "k m µ" } },
  { "voltage", "M L2 T-3 I-1", simplify = true, best = "mV V kV", { "volt|volts", "V", 1, si = "k m µ M" } },
  { "resistance", "M L2 T-3 I-2", simplify = true, best = "Ω kΩ MΩ", { "ohm|ohms", "Ω", 1, si = "k m M" } },
  { "amount", "N", { "mole|moles", "mol", 1, si = "k m µ n" } },
  {
    "density",
    "M L-3",
    { "kilogram per cubic meter|kilograms per cubic meter", "kg/m³", 1 },
    { "gram per cubic centimeter|grams per cubic centimeter", "g/cm³", 1000 },
    { "gram per milliliter|grams per milliliter", "g/mL", 1000 },
    { "kilogram per liter|kilograms per liter", "kg/L", 1000 },
    { "pound per cubic foot|pounds per cubic foot", "lb/ft³", LB / FT ^ 3, us = true },
    { "pound per gallon|pounds per gallon", "lb/gal", LB / GAL, us = true },
  },
  {
    "fuel economy",
    "L-2",
    { "mile per gallon|miles per gallon", "mpg MPG", 1609.344 / GAL, us = true },
    { "mile per imperial gallon|miles per imperial gallon, uk mpg, mpg uk", "", 1609.344 / IGAL, us = true },
    { "kilometer per liter|kilometers per liter, kilometre per litre|kilometres per litre", "km/L kmpl", 1e6 },
  },
  {
    "fuel consumption",
    "L2",
    {
      "liter per 100 kilometers|liters per 100 kilometers, litre per 100 kilometres|litres per 100 kilometres",
      "L/100km",
      1e-8,
    },
  },
  {
    "number",
    "",
    scalar = true,
    { "dozen|dozens", "", 12 },
    { "hundred|hundreds", "", 100 },
    { "thousand|thousands", "k", 1e3 },
    { "million|millions", "mn", 1e6 },
    { "billion|billions", "bn", 1e9 },
    { "trillion|trillions", "tn", 1e12 },
  },
}

local MONEY <const> = {
  AUD = "australian dollar|australian dollars; A$ AU$",
  BRL = "brazilian real|brazilian reals, real, reais; R$",
  CAD = "canadian dollar|canadian dollars; C$ CA$",
  CHF = "swiss franc|swiss francs, franc|francs",
  CNY = "yuan, renminbi, rmb, chinese yuan",
  CZK = "czech koruna|czech korunas, koruna; Kč",
  DKK = "danish krone|danish kroner",
  EUR = "euro|euros; €",
  GBP = "british pound|british pounds, pound sterling, quid; £",
  HKD = "hong kong dollar|hong kong dollars; HK$",
  HUF = "forint|forints",
  IDR = "rupiah|rupiahs; Rp",
  ILS = "shekel|shekels; ₪",
  INR = "rupee|rupees, indian rupee|indian rupees; ₹",
  ISK = "icelandic krona",
  JPY = "yen, japanese yen; ¥ 円",
  KRW = "won, korean won; ₩",
  MXN = "peso|pesos, mexican peso|mexican pesos; MX$",
  MYR = "ringgit|ringgits; RM",
  NOK = "norwegian krone|norwegian kroner",
  NZD = "new zealand dollar|new zealand dollars; NZ$",
  PHP = "philippine peso|philippine pesos; ₱",
  PLN = "zloty|zlotys, złoty|złotys; zł",
  RON = "leu, lei, romanian leu",
  SEK = "swedish krona|swedish kronor, krona, kronor",
  SGD = "singapore dollar|singapore dollars; S$",
  THB = "baht; ฿",
  TRY = "lira|liras, turkish lira; ₺",
  USD = "dollar|dollars, us dollar|us dollars, buck|bucks; $ US$",
  ZAR = "rand|rands",
}
local WORDY <const> = { try = true }

local ALT <const> = [[km mi, m ft, cm in, mm in, mi km, ft m, in cm, yd m, nmi km, kg lb, g oz, lb kg, oz g, st kg,
  t ton, ton t, L gal, mL floz, gal L, qt L, pt mL, cup mL, floz mL, tbsp mL, tsp mL, °C °F, °F °C, km/h mph,
  mph km/h, m/s km/h, kn km/h, ft/s m/s, ha acre, acre ha, m² ft², km² mi², ft² m², mi² km², cm² in², in² cm²,
  m³ ft³, ft³ m³, cm³ in³, in³ cm³, mpg L/100km, L/100km mpg, km/L mpg, kcal kJ, kJ kcal, hp kW, kW hp, psi bar,
  bar psi, kPa psi, N·m lbf·ft, lbf·ft N·m, N lbf, lbf N, kg/m³ lb/ft³, lb/ft³ kg/m³]]

M.SECOND = { m = "min", f = "ft", pt = "point", oz = "floz", g = "gee", pound = "GBP", pounds = "GBP", t = "tsp" }

local SI <const> = {
  { "Q", "quetta", 1e30 },
  { "R", "ronna", 1e27 },
  { "Y", "yotta", 1e24 },
  { "Z", "zetta", 1e21 },
  { "E", "exa", 1e18 },
  { "P", "peta", 1e15 },
  { "T", "tera", 1e12 },
  { "G", "giga", 1e9 },
  { "M", "mega", 1e6 },
  { "k", "kilo", 1e3 },
  { "h", "hecto", 1e2 },
  { "da", "deca", 1e1 },
  { "da", "deka", 1e1 },
  { "d", "deci", 1e-1 },
  { "c", "centi", 1e-2 },
  { "m", "milli", 1e-3 },
  { "µ", "micro", 1e-6 },
  { "μ", "micro", 1e-6 },
  { "u", "micro", 1e-6 },
  { "n", "nano", 1e-9 },
  { "p", "pico", 1e-12 },
  { "f", "femto", 1e-15 },
  { "a", "atto", 1e-18 },
  { "z", "zepto", 1e-21 },
  { "y", "yocto", 1e-24 },
  { "r", "ronto", 1e-27 },
  { "q", "quecto", 1e-30 },
}
local BIN <const> = {
  { "Ki", "kibi", 2 ^ 10 },
  { "Mi", "mebi", 2 ^ 20 },
  { "Gi", "gibi", 2 ^ 30 },
  { "Ti", "tebi", 2 ^ 40 },
  { "Pi", "pebi", 2 ^ 50 },
  { "Ei", "exbi", 2 ^ 60 },
}
local BLOCK <const> = { am = true, pm = true, at = true, as = true, mt = true }
local ALIAS <const> = {
  KB = "kB",
  mb = "MB",
  gb = "GB",
  tb = "TB",
  pb = "PB",
  mcg = "µg",
  kgs = "kg",
  kms = "km",
  kilo = "kg",
  kilos = "kg",
  mbps = "Mbps",
  gbps = "Gbps",
  cms = "cm",
  f = "°F",
  c = "°C",
}

local EXACT, LOWER, KIND, ALTS = {}, {}, {}, {}
M.kinds = {}

local function names(s)
  local out = {}
  for raw in s:gmatch("[^,]+") do
    local entry = raw:match("^%s*(.-)%s*$")
    local one, many = entry:match("^(.-)|(.*)$")
    out[#out + 1] = { one or entry, many or one or entry }
  end
  return out
end

local function word(key, d)
  key = key:lower()
  if not LOWER[key] then LOWER[key] = d end
  if key:find("-", 1, true) then word((key:gsub("-", " ")), d) end
end

local function def(kind, row, pre)
  local sym, pn, pf = pre and pre[1] or "", pre and pre[2] or "", pre and pre[3] or 1
  local ns = names(row[1])
  local syms = {}
  for s in row[2]:gmatch("%S+") do
    syms[#syms + 1] = sym .. s:gsub("_", " ")
  end
  local d = {
    name = pn .. ns[1][1],
    plural = pn .. ns[1][2],
    sym = syms[1],
    f = row[3] * pf,
    off = row.off,
    dim = kind.dim,
    dimkey = kind.key,
    kind = kind,
    us = row.us,
    em = row.em,
    delta = row.delta,
    gen = pre ~= nil,
    compound = kind.compound,
    scalar = kind.scalar,
  }
  for _, s in ipairs(syms) do
    if not EXACT[s] and not (pre and BLOCK[s]) then EXACT[s] = d end
  end
  for _, n in ipairs(ns) do
    word(pn .. n[1], d)
    word(pn .. n[2], d)
  end
  return d
end

local function listed(prefixes, p) return (" " .. (prefixes or "") .. " "):find(" " .. p .. " ", 1, true) ~= nil end

local function build()
  local later = {}
  for _, k in ipairs(KINDS) do
    local kind = { name = k[1], dim = vec(k[2]), simplify = k.simplify, scalar = k.scalar, best = k.best, list = {} }
    kind.key = M.key(kind.dim)
    local nz, one = 0, true
    for _, e in ipairs(kind.dim) do
      if e ~= 0 then
        nz = nz + 1
        one = one and e == 1
      end
    end
    kind.compound = nz > 1 or not one
    M.kinds[#M.kinds + 1] = kind
    if not KIND[kind.key] and not kind.scalar then KIND[kind.key] = kind end
    for i = 3, #k do
      local row = k[i]
      local d = def(kind, row)
      if not row.hide then kind.list[#kind.list + 1] = d end
      later[#later + 1] = { kind, row }
    end
  end
  for _, x in ipairs(later) do
    local kind, row = x[1], x[2]
    if row.si then
      for _, p in ipairs(SI) do
        local d = def(kind, row, p)
        if listed(row.si, p[1]) and p[2] ~= "deka" then kind.list[#kind.list + 1] = d end
      end
    end
    if row.bin then
      for _, p in ipairs(BIN) do
        local d = def(kind, row, p)
        if listed(row.bin, p[1]) then kind.list[#kind.list + 1] = d end
      end
    end
  end
  local money = { name = "currency", dim = vec("$"), list = {} }
  money.key = M.key(money.dim)
  KIND[money.key] = money
  M.kinds[#M.kinds + 1] = money
  local codes = {}
  for code in pairs(MONEY) do
    codes[#codes + 1] = code
  end
  table.sort(codes)
  for _, code in ipairs(codes) do
    local spec = MONEY[code]
    local ns, syms = spec:match("^(.-);%s*(.*)$")
    local d = { name = code, plural = code, sym = code, cur = code, dim = money.dim, dimkey = money.key, kind = money }
    money.list[#money.list + 1] = d
    EXACT[code] = d
    if not WORDY[code:lower()] then LOWER[code:lower()] = LOWER[code:lower()] or d end
    for _, n in ipairs(names(ns or spec)) do
      word(n[1], d)
      word(n[2], d)
    end
    for s in (syms or ""):gmatch("%S+") do
      EXACT[s] = EXACT[s] or d
    end
  end
  local ci = {}
  for s, d in pairs(EXACT) do
    local l = s:lower()
    if #s > 1 and not s:find("[%s/]") then ci[l] = (ci[l] == nil or ci[l] == d) and d or false end
  end
  for l, d in pairs(ci) do
    if d and not LOWER[l] and not BLOCK[l] then LOWER[l] = d end
  end
  for a, s in pairs(ALIAS) do
    EXACT[a] = EXACT[s] or LOWER[s]
  end
  for pair in ALT:gmatch("[^,]+") do
    local a, b = pair:match("(%S+)%s+(%S+)")
    local d = EXACT[a] or LOWER[a:lower()]
    if d then ALTS[d] = b end
  end
  for _, kind in ipairs(M.kinds) do
    table.sort(kind.list, function(a, b)
      if (a.us or false) ~= (b.us or false) then return not a.us end
      return (a.f or 0) < (b.f or 0)
    end)
  end
end
build()

function M.find(s) return EXACT[s] or LOWER[s:lower()] end
function M.phrase(s) return LOWER[s:lower()] end
function M.kind(key) return KIND[key] end
function M.alt(d) return ALTS[d.original or d] end

function M.interval(d)
  if d.delta or d.kind.name ~= "temperature" then return d end
  return EXACT["Δ" .. d.sym] or d
end

function M.scaled(d, o)
  if not o or not (d.em or d.sym == "px") or not (o.em or o.ppi) then return d end
  local f = IN / (o.ppi or 96) * (d.em and (o.em or 16) or 1)
  return setmetatable({ f = f, original = d }, { __index = d })
end

function M.set_rates(rates)
  for _, d in ipairs(KIND[M.key(vec("$"))].list) do
    local r = rates and tonumber(rates[d.cur])
    d.f = r and r > 0 and 1 / r or nil
  end
end
M.MONEY = M.key(vec("$"))

function M.best(kind, v, us)
  if not kind.best then
    for _, d in ipairs(kind.list) do
      if d.f == 1 and not d.gen then return d end
    end
    return nil
  end
  if not kind.bests then
    local metric, imperial = kind.best:match("^([^|]*)|?(.*)$")
    local function resolve(s)
      local out = {}
      for x in s:gmatch("%S+") do
        out[#out + 1] = EXACT[x] or LOWER[x:lower()]
      end
      return out
    end
    kind.bests = { resolve(metric), resolve(imperial) }
  end
  local list = us and #kind.bests[2] > 0 and kind.bests[2] or kind.bests[1]
  local pick = list[1]
  for _, d in ipairs(list) do
    if math.abs(v) >= d.f * (1 - 1e-12) then pick = d end
  end
  return pick
end

local SUP <const> = { [2] = "²", [3] = "³" }

local function part(d, p, plural)
  local w = plural and d.plural or d.name
  if p == 1 then return w end
  if d.kind.name == "length" and (p == 2 or p == 3) then return (p == 2 and "square " or "cubic ") .. w end
  return w .. (p == 2 and " squared" or p == 3 and " cubed" or (" to the " .. p))
end

local function split(u)
  local num, den = {}, {}
  for _, t in ipairs(u or {}) do
    if t.p > 0 then
      num[#num + 1] = t
    else
      den[#den + 1] = t
    end
  end
  return num, den
end

function M.name(u, one)
  local num, den = split(u)
  local out = {}
  for i, t in ipairs(num) do
    out[i] = part(t.d, t.p, i == #num and not one)
  end
  if #den > 0 then
    local per = {}
    for i, t in ipairs(den) do
      per[i] = part(t.d, -t.p, false)
    end
    out[#out + 1] = "per " .. table.concat(per, " ")
  end
  return table.concat(out, " ")
end

local function short(d, p, one)
  local s = d.sym or (one and d.name or d.plural)
  return p == 1 and s or s .. (SUP[p] or "^" .. p)
end

function M.sym(u, one)
  local num, den = split(u)
  local a, b = {}, {}
  for i, t in ipairs(num) do
    a[i] = short(t.d, t.p, one)
  end
  for i, t in ipairs(den) do
    b[i] = short(t.d, -t.p, true)
  end
  local s = #a > 0 and table.concat(a, "·") or "1"
  if #b == 1 then
    s = s .. "/" .. b[1]
  elseif #b > 1 then
    s = s .. "/(" .. table.concat(b, "·") .. ")"
  end
  return s
end

return M
