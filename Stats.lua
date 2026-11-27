local _, ns = ...

--[[
  How well observed drop counts fit an external drop chance.

  A line: k of n corpses dropped the item; the external database says chance p, measured over
  m corpses (m = 0: a chance without a sample, e.g. Classic's).
    m > 0   the external chance is itself uncertain: the counts are compared with the
            beta-binomial distribution (Beta(p*m + 0.5, (1-p)*m + 0.5), Jeffreys prior),
            what k out of n would look like if both samples came from the same chance.
    m = 0   binomial with chance p.
  The check is the two-sided p-value: the probability of counts at least as unlikely as k
  under the external chance. Small means the external chance probably doesn't hold now
  (changed in Forever, or a different mob): below 1% "changed?", below 5% "doubtful".
]]

local LOG2PI = math.log(2 * math.pi)
local LANCZOS = { 0.99999999999980993, 676.5203681218851, -1259.1392167224028, 771.32342877765313,
                  -176.61502916214059, 12.507343278686905, -0.13857109526572012, 9.9843695780195716e-6,
                  1.5056327351493116e-7 }

-- log Gamma(x), Lanczos approximation (g = 7).
local function lgamma(x)
  if x < 0.5 then return math.log(math.pi / math.abs(math.sin(math.pi * x))) - lgamma(1 - x) end
  x = x - 1
  local a, t = LANCZOS[1], x + 7.5
  for i = 1, 8 do a = a + LANCZOS[i + 1] / (x + i) end
  return 0.5 * LOG2PI + (x + 0.5) * math.log(t) - t + math.log(a)
end
ns.lgamma = lgamma

local function lchoose(n, k) return lgamma(n + 1) - lgamma(k + 1) - lgamma(n - k + 1) end
local function lbeta(a, b) return lgamma(a) + lgamma(b) - lgamma(a + b) end

-- log P(X = k) for n trials.
local function LogPmf(k, n, p, m)
  if m and m > 0 then
    local a, b = p * m + 0.5, (1 - p) * m + 0.5
    return lchoose(n, k) + lbeta(k + a, n - k + b) - lbeta(a, b)
  end
  if p <= 0 then return k == 0 and 0 or -math.huge end
  if p >= 1 then return k == n and 0 or -math.huge end
  return lchoose(n, k) + k * math.log(p) + (n - k) * math.log(1 - p)
end

local cache, cacheSize = {}, 0

-- Two-sided p-value of k drops in n corpses under chance p (0-1) measured over m corpses.
function ns.DropPValue(k, n, p, m)
  if n <= 0 then return nil end
  m = m or 0
  local key = k .. ":" .. n .. ":" .. p .. ":" .. m
  local hit = cache[key]
  if hit then return hit end
  local lk = LogPmf(k, n, p, m)
  local total = 0
  for x = 0, n do
    local lx = LogPmf(x, n, p, m)
    if lx <= lk + 1e-9 then total = total + math.exp(lx) end
  end
  total = math.min(1, total)
  if cacheSize > 20000 then cache, cacheSize = {}, 0 end
  cache[key], cacheSize = total, cacheSize + 1
  return total
end

-- "ok" | "doubtful" | "changed?" for a p-value, with a colour.
function ns.CheckText(pv)
  if not pv then return "|cffaaaaaa-|r", nil end
  if pv < 0.01 then return "|cffff4040changed?|r", "changed" end
  if pv < 0.05 then return "|cffffa040doubtful|r", "doubtful" end
  return "|cff40ff40ok|r", "ok"
end
