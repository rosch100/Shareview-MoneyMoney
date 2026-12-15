---@diagnostic disable: undefined-global
--
-- Equiniti Shareview Portfolio — MoneyMoney Web Banking Extension
-- Plugin Homepage: https://github.com/rosch100/Shareview-MoneyMoney
-- https://portfolio.shareview.co.uk
-- Dokumentation: README.md (Hub: https://github.com/rosch100/moneymoney-extensions)
-- API: https://moneymoney.app/api/webbanking/
--

WebBanking{
  version     = 1.07,
  url         = "https://portfolio.shareview.co.uk",
  services    = {"Shareview"},
  description = "Equiniti Shareview Portfolio - Login, MFA, Dokumente"
}

local CONSTANTS = {
  legacyAccountNumber = "shareview-portfolio",
  accountNumberPrefix = "SV.",
  baseUrl     = "https://portfolio.shareview.co.uk",
  loginUrl    = "https://portfolio.shareview.co.uk/7/Portfolio/default/en/anonymous/Pages/Login.aspx",
  holdingsUrl = "https://portfolio.shareview.co.uk/7/portfolio/default/en/Active/Pages/holdingssummary.aspx",
  statementsUrl = "https://portfolio.shareview.co.uk/7/Portfolio/default/en/active/Pages/ShareStatements.aspx",
  statementPdfPath = "/7/Portfolio/default/en/active/Pages/ViewPDFdocuments.aspx",
  statementsHistoryStart = "01/01/2000",
  statementsPageSizeAll = "1000",
  logoutUrl   = "https://portfolio.shareview.co.uk/7/Auth/Logoff.aspx",
  adfsUrl     = "https://www.equiniti.com/adfs/ls/",
  trustUrl    = "https://portfolio.shareview.co.uk/_trust/",
  allowedHosts = {
    "portfolio.shareview.co.uk",
    "www.equiniti.com",
  },
  userAgent   = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
}

local CREDENTIAL_REJECTION_MARKERS = {
  "username or password",
  "user id or password",
  "incorrect password",
  "invalid credentials",
  "details you have entered are incorrect",
}

local connection
local session = { cookies = "", persistedConnection = false }

local function trim(text)
  if not text then return "" end
  return (text:gsub("^%s*(.-)%s*$", "%1"))
end

local function normalizeAccountKey(key)
  if key == nil then
    return ""
  end
  return trim(tostring(key)):lower()
end

local function accountKeysMatch(storedKey, currentKey)
  storedKey = normalizeAccountKey(storedKey)
  currentKey = normalizeAccountKey(currentKey)
  if storedKey == "" or currentKey == "" then
    return true
  end
  return storedKey == currentKey
end

local function htmlDecode(text)
  if not text then return "" end
  text = text:gsub("&amp;", "&"):gsub("&lt;", "<"):gsub("&gt;", ">")
             :gsub("&quot;", "\""):gsub("&#39;", "'"):gsub("&nbsp;", " ")
  text = text:gsub("&#x([%da-fA-F]+);", function(h)
    local n = tonumber(h, 16); return n and string.char(n) or ""
  end)
  text = text:gsub("&#(%d+);", function(d)
    local n = tonumber(d); return n and string.char(n) or ""
  end)
  return text
end

local function stripTags(s)
  if not s then return "" end
  return trim(htmlDecode((s:gsub("<[^>]+>", " "):gsub("%s+", " "))))
end

function parseDobString(raw)
  if not raw then return nil, nil, nil end
  local d, m, y = trim(raw):match("^(%d+)[%./%-](%d+)[%./%-](%d+)$")
  if not d then return nil, nil, nil end
  return tonumber(d), tonumber(m), tonumber(y)
end

function isValidDob(day, month, year)
  if not (day and month and year) then return false end
  if day   < 1    or day   > 31   then return false end
  if month < 1    or month > 12   then return false end
  if year  < 1900 or year  > 2100 then return false end
  return true
end

function parseUsernameDob(rawUsername)
  if not rawUsername or rawUsername == "" then return nil end
  local user, dob = rawUsername:match("^([^|]+)|(.+)$")
  if not user then return trim(rawUsername) end
  return trim(user), parseDobString(dob)
end

--- Login identity without DOB suffix (multi-login accountKey / accountNumber).
function shareviewLoginUsername(rawUsername)
  local user = parseUsernameDob(rawUsername)
  if type(user) ~= "string" or user == "" then
    return nil
  end
  return user
end

function shareviewAccountNumberForUsername(username)
  if type(username) ~= "string" or username == "" then
    return nil
  end
  return CONSTANTS.accountNumberPrefix .. username
end

function shareviewAccountNameForUsername(username)
  if type(username) ~= "string" or username == "" then
    return "Shareview"
  end
  return "Shareview (" .. username .. ")"
end

function isLegacyShareviewAccountNumber(accountNumber)
  return accountNumber == CONSTANTS.legacyAccountNumber
end

function knownAccountsIncludeLegacyShareview(knownAccounts)
  if type(knownAccounts) ~= "table" then
    return false
  end
  for _, acc in ipairs(knownAccounts) do
    if type(acc) == "table" and isLegacyShareviewAccountNumber(acc.accountNumber) then
      return true
    end
  end
  return false
end

function matchesActiveShareviewAccount(accountNumber)
  if type(accountNumber) ~= "string" or accountNumber == "" then
    return false
  end
  -- Existing MoneyMoney accounts keep shareview-portfolio; still refresh.
  if isLegacyShareviewAccountNumber(accountNumber) then
    return type(session.loginUsername) == "string" and session.loginUsername ~= ""
  end
  local expected = session.accountNumber
  return type(expected) == "string" and accountNumber == expected
end

function parseCurrencyValue(raw)
  if not raw then return nil, nil, nil end
  local parts = {}
  for part in (raw .. "|"):gmatch("([^|]*)|") do parts[#parts + 1] = part end
  if #parts < 2 then return nil, nil, nil end
  local currency = trim(parts[1])
  local value = tonumber(parts[2])
  if not value then return nil, nil, nil end
  if currency == "GBX" or currency == "GBp" then return value / 100, "GBX", value end
  return value, currency, value
end

local function normalizeCurrency(c)
  if c == "GBX" or c == "GBp" then return "GBP" end
  if not c or c == "" then return nil end
  return c
end

local function submitForm(formNode)
  if not formNode or formNode:length() == 0 then
    return nil, "Form-Element nicht gefunden (XPath traf nicht)."
  end
  -- Empty action posts to the current document URL (already on an allowlisted host).
  local action = formNode:attr("action")
  if type(action) == "string" and trim(action) ~= "" then
    local _, actionErr = checkFederationFormAction(action)
    if actionErr then
      return nil, actionErr
    end
  end
  local content = connection:request(formNode:submit())
  return content
end

local function mfaChallenge(text)
  return {
    title     = "Shareview Authentifizierung",
    challenge = text or "Bitte den 6-stelligen Authentication Code aus der Shareview-App oder E-Mail eingeben.",
    label     = "Authentication Code"
  }
end

function SupportsBank(protocol, bankCode)
  return protocol == ProtocolWebBanking and bankCode == "Shareview"
end

function restoreShareviewConnection(accountKey)
  local storage = rawget(_G, "LocalStorage")
  accountKey = accountKey or ""
  if not storage then
    connection = Connection()
    session.persistedConnection = false
    connection.language = "en-GB"
    connection.useragent = CONSTANTS.userAgent
    return false
  end

  storage.connectionsByAccount = storage.connectionsByAccount or {}
  local entry = storage.connectionsByAccount[accountKey]
  if storage.connection ~= nil and storage.connectionAccountKey == accountKey then
    entry = entry or {}
    entry.connection = storage.connection
    if type(storage.sessionCookies) == "string"
        and storage.sessionCookies ~= ""
        and entry.sessionCookies == nil then
      entry.sessionCookies = storage.sessionCookies
    end
    storage.connectionsByAccount[accountKey] = entry
  end
  local canReuse = entry ~= nil and entry.connection ~= nil
  if canReuse then
    connection = entry.connection
    session.persistedConnection = true
  else
    connection = Connection()
    entry = entry or {}
    entry.connection = connection
    storage.connectionsByAccount[accountKey] = entry
    session.persistedConnection = true
  end
  storage.connection = connection
  storage.connectionAccountKey = accountKey
  connection.language = "en-GB"
  connection.useragent = CONSTANTS.userAgent
  return canReuse
end

function applyShareviewCookieHeader(cookieHeader)
  local formatted = trim(cookieHeader or "")
  if formatted == "" then
    return false
  end
  session.cookies = formatted
  if connection and type(connection.setCookie) == "function" then
    for pair in formatted:gmatch("[^;]+") do
      local name, value = pair:match("^%s*([^=]+)=(.+)$")
      if name and value then
        pcall(function()
          connection:setCookie(trim(name) .. "=" .. trim(value))
        end)
      end
    end
  end
  return true
end

function collectShareviewCookieHeader()
  if connection and type(connection.getCookies) == "function" then
    local jarCookies = connection:getCookies()
    if type(jarCookies) == "string" and jarCookies ~= "" then
      return jarCookies
    end
  end
  if type(session.cookies) == "string" and session.cookies ~= "" then
    return session.cookies
  end
  return nil
end

function persistShareviewSessionCookies()
  local cookies = collectShareviewCookieHeader()
  if not cookies or not cookies:match("FedAuth=") then
    return false
  end
  local storage = rawget(_G, "LocalStorage")
  if not storage then
    session.cookies = cookies
    return false
  end
  local accountKey = session.accountKey or storage.connectionAccountKey or ""
  if accountKey == "" then
    return false
  end
  storage.connectionsByAccount = storage.connectionsByAccount or {}
  local entry = storage.connectionsByAccount[accountKey] or {}
  entry.connection = connection
  entry.sessionCookies = cookies
  storage.connectionsByAccount[accountKey] = entry
  storage.sessionCookies = cookies
  storage.sessionAccountKey = accountKey
  storage.connection = connection
  storage.connectionAccountKey = accountKey
  session.cookies = cookies
  return true
end

function tryRestoreShareviewSessionCookies(accountKey)
  local storage = rawget(_G, "LocalStorage")
  if not storage then
    return false
  end
  accountKey = accountKey or ""
  local cookies = nil
  local entry = storage.connectionsByAccount and storage.connectionsByAccount[accountKey]
  if entry and type(entry.sessionCookies) == "string" and entry.sessionCookies ~= "" then
    cookies = entry.sessionCookies
  elseif type(storage.sessionCookies) == "string" and storage.sessionCookies ~= "" then
    if accountKeysMatch(storage.sessionAccountKey or "", accountKey) then
      cookies = storage.sessionCookies
    end
  end
  if not cookies or not cookies:match("FedAuth=") then
    return false
  end
  return applyShareviewCookieHeader(cookies)
end

function tryHoldingsWithCurrentSession()
  local holdings = connection:get(CONSTANTS.holdingsUrl)
  if holdings and holdings ~= "" and isLoggedInPage(holdings) then
    session.holdingsHtmlString = holdings
    persistShareviewSessionCookies()
    return true, holdings
  end
  return false, holdings
end

function isHealthCheckPage(content)
  if not content then return false end
  return content:find("HealthCheckLanding", 1, true) ~= nil
    or content:find("Account Health Check", 1, true) ~= nil
end

function bindShareviewLoginIdentity(rawUsername)
  local username = shareviewLoginUsername(rawUsername)
  if not username then
    session.loginUsername = nil
    session.accountNumber = nil
    return nil
  end
  session.loginUsername = username
  session.accountNumber = shareviewAccountNumberForUsername(username)
  return username
end

function InitializeSession2(protocol, bankCode, step, credentials, interactive)
  if step == 1 then
    local rawUsername = credentials and credentials[1] or ""
    local accountKey = bindShareviewLoginIdentity(rawUsername) or rawUsername
    session.accountKey = accountKey
    session.holdingsHtmlString = nil
    restoreShareviewConnection(accountKey)

    if tryHoldingsWithCurrentSession() then
      return nil
    end
    if tryRestoreShareviewSessionCookies(accountKey) and tryHoldingsWithCurrentSession() then
      return nil
    end
    return loginStep1(credentials, interactive)
  end
  restoreShareviewConnection(session.accountKey or "")
  if session.awaitingDob then return submitDobAndLogin(credentials[1]) end
  if session.awaitingMfa then return submitMfaCode(credentials) end
  return "Anmeldesitzung abgelaufen. Bitte erneut anmelden."
end

function loginStep1(credentials, interactive)
  local rawUsername = credentials[1]
  local password    = credentials[2]

  if not password or password == "" then return "Bitte ein Shareview-Passwort eingeben." end
  if password:match("^COOKIE:") then return loginWithImportedCookies(password:sub(8)) end

  local username, day, month, year = parseUsernameDob(rawUsername)
  if not username or username == "" then
    return "Bitte einen Shareview-Benutzernamen eingeben."
  end

  if day and month and year then
    if not isValidDob(day, month, year) then
      return "Ungültiges Geburtsdatum im Benutzernamen. Format: \"username|TT.MM.JJJJ\"."
    end
    return submitCredentials(username, password, day, month, year)
  end

  if interactive == false then
    return "Geburtsdatum fehlt. Bitte den Benutzernamen einmalig als \"username|TT.MM.JJJJ\" speichern (z.B. \"" .. username .. "|01.01.1970\"), damit das automatische Sync funktioniert."
  end

  session.awaitingDob = true
  session.pendingUsername = username
  session.pendingPassword = password
  return {
    title     = "Geburtsdatum erforderlich",
    challenge = "Bitte das Geburtsdatum für Shareview eingeben (Format TT.MM.JJJJ).\n\nTipp: Speichere es dauerhaft als Teil des Benutzernamens (\"" .. username .. "|01.01.1970\"), dann entfällt diese Abfrage künftig.",
    label     = "Geburtsdatum (TT.MM.JJJJ)"
  }
end

function submitDobAndLogin(dobRaw)
  session.awaitingDob = false
  local username, password = session.pendingUsername, session.pendingPassword
  session.pendingUsername, session.pendingPassword = nil, nil
  if not username or not password then
    return "Anmeldesitzung für das Geburtsdatum abgelaufen. Bitte erneut anmelden."
  end

  local day, month, year = parseDobString(dobRaw)
  if not isValidDob(day, month, year) then
    return "Ungültiges Geburtsdatum. Erwartet: TT.MM.JJJJ (z.B. 01.01.1970)."
  end
  return submitCredentials(username, password, day, month, year)
end

function submitCredentials(username, password, day, month, year)
  local content = connection:get(CONSTANTS.loginUrl)
  if not content or content == "" then
    return "Login fehlgeschlagen: Login-Seite nicht erreichbar."
  end

  local html = HTML(content)

  html:xpath('//input[contains(@id, "UserLocate2UC1_rpt_ctl00_txtInput")]'):attr("value", username)
  html:xpath('//input[contains(@id, "UserLocate2UC1_rpt_ctl02_txtInput")]'):attr("value", password)
  html:xpath('//select[contains(@id, "drpDay")]/option[@value="'   .. day   .. '"]'):attr("selected", "selected")
  html:xpath('//select[contains(@id, "drpMonth")]/option[@value="' .. month .. '"]'):attr("selected", "selected")
  html:xpath('//select[contains(@id, "drpYear")]/option[@value="'  .. year  .. '"]'):attr("selected", "selected")

  local locateBtn = html:xpath('//input[contains(@id, "btnLocate") or contains(@name, "btnLocate")]'):attr("name")
  html:xpath('//input[@name="__EVENTTARGET"]'):attr("value", locateBtn or "")

  local mfaContent, submitErr = submitForm(html:xpath('//form[@name="aspnetForm"]'))
  if submitErr then return "Login fehlgeschlagen: " .. submitErr end
  if not mfaContent or mfaContent == "" then
    return "Login fehlgeschlagen: Keine Antwort vom Server."
  end

  if isLoggedInPage(mfaContent) then
    session.holdingsHtmlString = mfaContent
    persistShareviewSessionCookies()
    return nil
  end

  local loginError = extractLoginError(HTML(mfaContent))
  if loginError then
    if isCredentialRejectionMessage(loginError) then
      return LoginFailed
    end
    return "Login fehlgeschlagen: " .. loginError
  end
  if not isMfaPage(mfaContent) then
    return "Login fehlgeschlagen: Unerwartete Antwort. Bitte Zugangsdaten und Geburtsdatum prüfen."
  end

  session.mfaHtmlString = mfaContent
  session.awaitingMfa = true
  return mfaChallenge()
end

function submitMfaCode(credentials)
  if not session.mfaHtmlString then
    return "MFA-Session abgelaufen. Bitte erneut anmelden."
  end

  local code = credentials[1]
  if not code or not code:match("^%s*%d+%s*$") then
    return mfaChallenge("Ungültiger Authentication Code (nur Ziffern). Bitte erneut eingeben.")
  end
  code = trim(code)

  local mfaHtml = HTML(session.mfaHtmlString)
  mfaHtml:xpath('//input[contains(@id, "txtVerificationCode") or contains(@name, "txtVerificationCode")]'):attr("value", code)
  local submitBtn = mfaHtml:xpath('//input[contains(@id, "btnSubmitOtp") or contains(@name, "btnSubmitOtp")]'):attr("name")
  mfaHtml:xpath('//input[@name="__EVENTTARGET"]'):attr("value", submitBtn or "")

  local otpResponse, submitErr = submitForm(mfaHtml:xpath('//form[@name="aspnetForm"]'))

  if submitErr then
    session.awaitingMfa = false
    session.mfaHtmlString = nil
    return "MFA fehlgeschlagen: " .. submitErr
  end
  if not otpResponse then
    session.awaitingMfa = false
    session.mfaHtmlString = nil
    return "MFA fehlgeschlagen: Keine Antwort vom Server."
  end

  if otpResponse:match("Please enter a 6 digit Authentication Code")
     or otpResponse:match('id="otpErrorLabelWrapper"[^>]*>%s*<span>') then
    session.mfaHtmlString = otpResponse
    return mfaChallenge("Authentication Code abgelehnt. Bitte erneut versuchen.")
  end

  session.awaitingMfa = false
  session.mfaHtmlString = nil
  local hopContent, hopErr = followFederationHops(otpResponse, 5)
  return finishMfaAfterFederation(hopContent, hopErr)
end

function finishMfaAfterFederation(hopContent, hopErr)
  if hopErr then
    return hopErr
  end
  local loggedIn, holdings = tryHoldingsWithCurrentSession()
  if loggedIn then
    return nil
  end
  if isHealthCheckPage(holdings) then
    return "Shareview verlangt einen Account Health Check. Bitte im Shareview-Portal (portfolio.shareview.co.uk) mit diesem Konto anmelden, die Prüfung abschließen und danach die Anmeldung in MoneyMoney erneut starten."
  end
  return "MFA fehlgeschlagen. Bitte Anmeldung erneut starten; bei wiederholten Fehlversuchen kann das Konto temporaer gesperrt sein."
end

function resolveFederationActionUrl(action)
  action = trim(action)
  if action == "" then
    return nil, "Federation-Hop: Form action fehlt"
  end
  if action:match("^https?://") then
    if not action:match("^https://") then
      return nil, "Federation-Hop: nur https:// erlaubt"
    end
    return action, nil
  end
  if action:sub(1, 1) == "/" then
    return CONSTANTS.baseUrl .. action, nil
  end
  action = action:gsub("^%./", "")
  return CONSTANTS.baseUrl .. "/" .. action, nil
end

function hostFromUrl(url)
  if type(url) ~= "string" or url == "" then
    return nil
  end
  local host = url:match("^https?://([^/?#]+)")
  if not host then
    return nil
  end
  host = host:lower()
  host = host:gsub(":443$", ""):gsub(":80$", "")
  return host
end

function isAllowedFederationHost(host)
  if not host or host == "" then
    return false
  end
  host = host:lower()
  for _, allowed in ipairs(CONSTANTS.allowedHosts) do
    if host == allowed:lower() then
      return true
    end
  end
  return false
end

function checkFederationFormAction(action)
  local absolute, resolveErr = resolveFederationActionUrl(action)
  if resolveErr then
    return nil, resolveErr
  end
  local host = hostFromUrl(absolute)
  if not host then
    return nil, "Federation-Hop: Form action ohne Host"
  end
  if not isAllowedFederationHost(host) then
    return nil, "Federation-Hop zu nicht erlaubtem Host: " .. host
  end
  return absolute, nil
end

function followFederationHops(content, maxHops)
  for _ = 1, (maxHops or 5) do
    if not content or content == "" then return content, nil end
    local html = HTML(content)
    local form = html:xpath('//form[@name="hiddenform"]')
    local title = html:xpath('//title'):text() or ""
    local isAutoPost = title:match("Working") ~= nil
                       or content:match("document%.forms%[0%]%.submit") ~= nil
                       or content:match('<form[^>]+name="hiddenform"') ~= nil
    if not isAutoPost or not form or form:length() == 0 then return content, nil end

    local action = form:attr("action")
    local _, actionErr = checkFederationFormAction(action)
    if actionErr then
      return nil, actionErr
    end

    local nextContent, hopErr = submitForm(form)
    if hopErr then
      return nil, hopErr
    end
    content = nextContent
  end
  return content, nil
end

function loginWithImportedCookies(cookieString)
  local formatted = trim(cookieString)
  if formatted:match(",") and not formatted:match(";") then
    formatted = formatted:gsub("%s*,%s*", "; ")
  end
  if not formatted:match("=") then
    return "Ungültiges Cookie-Format. Erwartet: name=value;name2=value2"
  end
  if not formatted:match("FedAuth=") then
    return "FedAuth-Cookie fehlt. Bitte erneut nach erfolgreichem Login exportieren."
  end

  local response = connection:request("GET", CONSTANTS.holdingsUrl, nil, nil, {
    ["Accept"]          = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
    ["Accept-Language"] = "en-GB,en;q=0.9",
    ["Cookie"]          = formatted
  })

  if not response or not isLoggedInPage(response) then
    return "Cookie-Import fehlgeschlagen. Cookies abgelaufen — bitte erneut exportieren."
  end

  applyShareviewCookieHeader(formatted)
  session.holdingsHtmlString = response
  persistShareviewSessionCookies()
  return nil
end

function isLoggedInPage(content)
  if not content then return false end
  if content:match('id="TotalIndicativeValue"') then return true end
  if content:match("My Holdings Summary") then return true end
  if content:find("holdingssummary", 1, true) and content:match("BaseHoldingSummaryUC1") then
    return true
  end
  if content:find("ShareStatements.aspx", 1, true)
      or content:find("DocumentSummaryUC1", 1, true) then
    return true
  end
  return false
end

function isMfaPage(content)
  if not content then return false end
  return content:lower():find("authentication code", 1, true) ~= nil
end

function extractLoginError(htmlNode)
  if not htmlNode then return nil end
  local candidates = {
    '//*[contains(@class, "ErrorMessage")]',
    '//*[contains(@id, "lblError")]',
    '//*[contains(@id, "ErrorLabel")]'
  }
  for _, xp in ipairs(candidates) do
    local node = htmlNode:xpath(xp)
    if node then
      local text = trim(node:text() or "")
      if text ~= "" then return text end
    end
  end
  return nil
end

function isCredentialRejectionMessage(message)
  if type(message) ~= "string" then
    return false
  end
  local normalized = message:lower()
  for _, marker in ipairs(CREDENTIAL_REJECTION_MARKERS) do
    if normalized:find(marker, 1, true) then
      return true
    end
  end
  return false
end

function ListAccounts(knownAccounts)
  if not session.holdingsHtmlString then
    session.holdingsHtmlString = connection:get(CONSTANTS.holdingsUrl)
  end
  if not session.holdingsHtmlString or not isLoggedInPage(session.holdingsHtmlString) then
    return "Holdings-Seite nicht zugänglich. Session abgelaufen?"
  end
  local username = session.loginUsername
  local accountNumber = session.accountNumber
  if type(username) ~= "string" or username == ""
      or type(accountNumber) ~= "string" or accountNumber == "" then
    return "Shareview: Login-Benutzername fehlt für die Kontonummer."
  end
  -- Keep offering the legacy number when MoneyMoney already has that account.
  if knownAccountsIncludeLegacyShareview(knownAccounts) then
    accountNumber = CONSTANTS.legacyAccountNumber
  end
  return {
    {
      name          = shareviewAccountNameForUsername(username),
      accountNumber = accountNumber,
      portfolio     = true,
      currency      = "GBP",
      type          = AccountTypePortfolio,
      bankCode      = "Shareview",
      attributes    = {"statements"}
    }
  }
end

function RefreshAccount(account, since)
  if not account or type(account.accountNumber) ~= "string" then
    error("Shareview: Kontoabruf für unbekanntes Konto nicht möglich.")
  end
  if not matchesActiveShareviewAccount(account.accountNumber) then
    error("Shareview: Kontoabruf für unbekanntes Konto nicht möglich.")
  end

  -- Die Anmeldung hat die Holdings-Seite bereits geladen und geprüft (InitializeSession2).
  local html = session.holdingsHtmlString
  if not html then
    error("Shareview: Kontoabruf fehlgeschlagen, Holdings-Seite ist nicht authentifiziert.")
  end
  if not html:find("summaryDataItemRow", 1, true) then
    error("Shareview: Positionsbereich fehlt in der Serverantwort.")
  end

  local securities, incompletePositions = parseHoldings(html)
  if incompletePositions > 0 then
    error("Shareview: Kontoabruf enthält unvollständige Portfoliodaten.")
  end
  local balance = parseTotalIndicativeValue(html)
  if balance == nil and #securities == 0 then
    error("Shareview: Kontoabruf lieferte keine vollständigen Portfoliodaten.")
  end

  local portfolio = { securities = securities }
  if balance ~= nil then
    portfolio.balance = balance
  end
  return portfolio
end

function parseTotalIndicativeValue(htmlString)
  if not htmlString then return nil, nil end
  local block = htmlString:match('id="TotalIndicativeValue"[^>]*>%s*<span[^>]*>([^<]+)<')
                or htmlString:match('id="TotalIndicativeValue".-currencyChange[^>]*>([^<]+)<')
  if not block then return nil, nil end
  local amount, native = parseCurrencyValue(block)
  return amount, normalizeCurrency(native)
end

function parseHoldings(htmlString)
  local securities = {}
  local incompletePositions = 0
  if not htmlString then return securities, incompletePositions end
  for row in htmlString:gmatch('<tr[^>]*summaryDataItemRow[^>]*>(.-)</tr>') do
    local sec = parseHoldingRow(row)
    if sec then
      securities[#securities + 1] = sec
    else
      incompletePositions = incompletePositions + 1
    end
  end
  return securities, incompletePositions
end

local function extractIsin(row)
  -- Lua-Patterns kennen kein {n}; daher per Längen-/Format-Check validieren.
  local candidate = row:match("externalid=([A-Z0-9]+)") or ""
  if #candidate == 12 and candidate:match("^[A-Z][A-Z][A-Z0-9]+[0-9]$") then
    return candidate
  end
  return ""
end

local function extractCurrencyCell(cell)
  if not cell then return nil end
  return cell:match('<span class="original">([^<]+)</span>')
      or cell:match('currencyChange[^>]*>([^<]+)<span')
      or cell:match('currencyChangeIgnoreNative[^>]*>([^<]+)<span')
end

function parseHoldingRow(row)
  if not row then return nil end

  local holdingCell = row:match('headers="holding"[^>]*>(.-)</td>') or ""
  local name = trim(htmlDecode(holdingCell:match("<strong>%s*([^<]+)%s*</strong>") or ""))
  if name == "" then return nil end

  local subAccount = holdingCell:match("</strong>%s*<br/?>%s*([^<]+)")
  if subAccount then subAccount = trim(htmlDecode(subAccount)) end
  local fullName = name
  if subAccount and subAccount ~= "" and not subAccount:match("Shareholder Ref") then
    fullName = name .. " (" .. subAccount .. ")"
  end

  local shareholderRef = trim(holdingCell:match("Shareholder Ref No:%s*([%w%-]+)") or "")

  local quantityCell = row:match('headers="quantity"[^>]*>(.-)</td>') or ""
  local quantityStr  = (quantityCell:match('<bdo[^>]*>%s*([%d%.,]+)%s*</bdo>') or stripTags(quantityCell) or ""):gsub(",", "")
  local quantity     = tonumber(quantityStr)
  if quantity == nil then return nil end

  local priceCell = row:match('headers="price"[^>]*>(.-)</td>')
  local pricePerShare, priceNative = parseCurrencyValue(extractCurrencyCell(priceCell))

  local valueCell = row:match('headers="value"[^>]*>(.-)</td>')
  local amount, valueNative = parseCurrencyValue(extractCurrencyCell(valueCell))

  if not amount and pricePerShare and quantity > 0 then
    amount = pricePerShare * quantity
  end
  if not pricePerShare and amount and quantity > 0 then
    pricePerShare = amount / quantity
    priceNative = valueNative
  end
  local priceCurrency = normalizeCurrency(priceNative)
  local amountCurrency = normalizeCurrency(valueNative or priceNative)
  if not pricePerShare or not amount or not priceCurrency or not amountCurrency then
    return nil
  end

  return {
    name                     = fullName,
    isin                     = extractIsin(row),
    securityNumber           = shareholderRef,
    quantity                 = quantity,
    price                    = pricePerShare,
    currencyOfPrice          = priceCurrency,
    amount                   = amount,
    currencyOfOriginalAmount = amountCurrency
  }
end

function parseShareviewStatementDate(dateStr)
  if type(dateStr) ~= "string" then
    return nil, nil
  end
  local day, month, year = trim(dateStr):match("^(%d%d)/(%d%d)/(%d%d%d%d)$")
  if not day then
    return nil, nil
  end
  day, month, year = tonumber(day), tonumber(month), tonumber(year)
  if not day or not month or not year then
    return nil, nil
  end
  local timestamp = os.time({year = year, month = month, day = day, hour = 12})
  if not timestamp then
    return nil, nil
  end
  local normalized = os.date("*t", timestamp)
  if normalized.year ~= year or normalized.month ~= month or normalized.day ~= day then
    return nil, nil
  end
  return string.format("%04d-%02d-%02d", year, month, day), timestamp
end

function shareviewStatementPdfUrl(docId)
  if type(docId) ~= "string" or not docId:match("^%d+$") then
    error("Shareview: Statement-Dokument-ID fehlt oder ist ungültig.")
  end
  return CONSTANTS.baseUrl .. CONSTANTS.statementPdfPath .. "?s=" .. docId
end

function isPdfResponse(response, _mimeType)
  return type(response) == "string" and response:sub(1, 4) == "%PDF"
end

function parseShareviewDocuments(html)
  local statements = {}
  if type(html) ~= "string" or html == "" then
    return statements
  end
  local seen = {}
  for row in html:gmatch("<tr[^>]*summaryDataItemRow[^>]*>(.-)</tr>") do
    local docId = row:match("[Vv]iewPDFdocuments%.aspx%?s=(%d+)")
    if docId and not seen[docId] then
      local cells = {}
      for td in row:gmatch("<td[^>]*>(.-)</td>") do
        cells[#cells + 1] = stripTags(td)
      end
      local company = cells[1] or ""
      local description = cells[3] or ""
      local dateStr = cells[4] or ""
      if description == "" then
        error("Shareview: Dokumentbeschreibung fehlt für ID " .. docId)
      end
      local periodEnd = parseShareviewStatementDate(dateStr)
      if not periodEnd then
        error("Shareview: Dokumentdatum fehlt oder ist ungültig: " .. tostring(dateStr))
      end
      seen[docId] = true
      local name = description
      if company ~= "" then
        name = company .. " — " .. description
      end
      statements[#statements + 1] = {
        id = docId,
        type = "Statement",
        name = name,
        periodEnd = periodEnd,
        generatedDate = periodEnd,
        formats = "PDF"
      }
    end
  end
  return statements
end

local function buildKnownIdentifierSet(knownIdentifiers)
  local knownSet = {}
  if type(knownIdentifiers) ~= "table" then
    return knownSet
  end
  for key, value in pairs(knownIdentifiers) do
    if type(key) == "number" and type(value) == "string" then
      knownSet[value] = true
    elseif type(key) == "string" then
      knownSet[key] = true
    end
  end
  return knownSet
end

local function formatUkDate(timestamp)
  return os.date("%d/%m/%Y", timestamp)
end

local function ensureShareviewStatementSession()
  if connection then
    return true
  end
  local storage = rawget(_G, "LocalStorage")
  local accountKey = (session and session.accountKey) or ""
  if storage and accountKey == "" then
    accountKey = storage.connectionAccountKey or storage.sessionAccountKey or ""
  end
  restoreShareviewConnection(accountKey)
  tryRestoreShareviewSessionCookies(accountKey)
  return connection ~= nil
end

function extractShareviewFilterStartDate(html)
  if type(html) ~= "string" then
    return nil
  end
  return html:match(
    'DateRangeFilterUC1_txtStartDate"[^>]*value="(%d%d/%d%d/%d%d%d%d)"'
  ) or html:match(
    'name="[^"]*txtStartDate"[^>]*value="(%d%d/%d%d/%d%d%d%d)"'
  ) or html:match(
    'value="(%d%d/%d%d/%d%d%d%d)"[^>]*name="[^"]*txtStartDate"'
  )
end

local function applyShareviewStatementsHistoryFilter(htmlNode, formNode)
  local endDate = formatUkDate(os.time())
  htmlNode:xpath(
    '//input[contains(@id, "DateRangeFilterUC1_txtStartDate") or contains(@name, "txtStartDate")]'
  ):attr("value", CONSTANTS.statementsHistoryStart)
  htmlNode:xpath(
    '//input[contains(@id, "DateRangeFilterUC1_txtEndDate") or contains(@name, "txtEndDate")]'
  ):attr("value", endDate)

  local pageSize = htmlNode:xpath(
    '//select[contains(@id, "drpPageSize") or contains(@name, "drpPageSize")]'
  )
  if pageSize and pageSize:length() > 0 then
    pageSize:xpath("./option"):each(function(_, option)
      option:attr("selected", "")
    end)
    pageSize:xpath(
      './option[@value="' .. CONSTANTS.statementsPageSizeAll .. '"]'
    ):attr("selected", "selected")
    pageSize:attr("value", CONSTANTS.statementsPageSizeAll)
  end

  local statusAll = htmlNode:xpath(
    '//input[contains(@id, "rbStatusAll") or (@name and contains(@name, "statusFilter") and @value="rbStatusAll")]'
  )
  if statusAll and statusAll:length() > 0 then
    statusAll:attr("checked", "checked")
  end

  local filterBtn = htmlNode:xpath(
    '//input[contains(@id, "DateRangeFilterUC1_btnFilter") or contains(@name, "btnFilter")]'
  ):attr("name")
  if not filterBtn or filterBtn == "" then
    return nil, "Shareview: Statement-Filterbutton fehlt."
  end
  htmlNode:xpath('//input[@name="__EVENTTARGET"]'):attr("value", filterBtn)
  return submitForm(formNode)
end

local function loadShareviewStatementsHtml()
  local response = connection:get(CONSTANTS.statementsUrl)
  if not response or response == "" then
    return nil, "Shareview: Dokumentenseite konnte nicht geladen werden."
  end
  if not isLoggedInPage(response) then
    return nil, "Shareview: Keine aktive Sitzung für Statements."
  end

  local html = HTML(response)
  local form = html:xpath('//form[@name="aspnetForm"]')
  if not form or form:length() == 0 then
    return nil, "Shareview: Statement-Formular fehlt."
  end

  local filtered, submitErr = applyShareviewStatementsHistoryFilter(html, form)
  if submitErr then
    return nil, "Shareview: Statement-Filter fehlgeschlagen: " .. submitErr
  end
  if not filtered or filtered == "" or not isLoggedInPage(filtered) then
    return nil, "Shareview: Statement-Filter lieferte keine gültige Dokumentenliste."
  end

  local startDate = extractShareviewFilterStartDate(filtered)
  if startDate ~= CONSTANTS.statementsHistoryStart then
    return nil, "Shareview: Historien-Filter wurde nicht übernommen (Start="
      .. tostring(startDate) .. ")."
  end

  return filtered, nil
end

function GetAvailableStatements(account, _since, knownIdentifiers)
  if not ensureShareviewStatementSession() then
    return "Shareview: Keine aktive Sitzung für Statements."
  end
  if account and type(account.accountNumber) == "string"
      and not matchesActiveShareviewAccount(account.accountNumber) then
    return "Shareview: Statement-Abruf für unbekanntes Konto nicht möglich."
  end

  local html, err = loadShareviewStatementsHtml()
  if err then
    return err
  end

  local knownSet = buildKnownIdentifierSet(knownIdentifiers)
  local available = {}
  for _, statement in ipairs(parseShareviewDocuments(html)) do
    if not knownSet[statement.id] then
      available[#available + 1] = statement
    end
  end
  return available
end

function GetStatement(account, statementId)
  local docId = statementId
  if type(statementId) == "table" then
    docId = statementId.id or statementId.statementId
  end
  if type(docId) ~= "string" or not docId:match("^%d+$") then
    return "Shareview: Statement-ID fehlt oder ist ungültig."
  end
  if not ensureShareviewStatementSession() then
    return "Shareview: Keine aktive Sitzung für Statement-Download."
  end
  if account and type(account.accountNumber) == "string"
      and not matchesActiveShareviewAccount(account.accountNumber) then
    return "Shareview: Statement-Download für unbekanntes Konto nicht möglich."
  end

  local url = shareviewStatementPdfUrl(docId)
  local response, _, mimeType = connection:request(
    "GET",
    url,
    nil,
    nil,
    {
      ["Accept"] = "application/pdf,application/octet-stream,*/*",
      ["Accept-Language"] = "en-GB,en;q=0.9",
      ["Referer"] = CONSTANTS.statementsUrl,
      ["User-Agent"] = CONSTANTS.userAgent
    }
  )
  if isPdfResponse(response, mimeType) then
    return response
  end
  return "Shareview: Statement-Download lieferte kein PDF."
end

function FetchStatements(accounts, knownIdentifiers, _step, _credentials, _interactive)
  if type(accounts) ~= "table" or not accounts[1] then
    return "Shareview: Kein Konto für den Statement-Abruf übergeben."
  end

  local knownSet = buildKnownIdentifierSet(knownIdentifiers)
  local available = GetAvailableStatements(accounts[1], nil, knownSet)
  if type(available) ~= "table" then
    return available
  end

  local statements = {}
  for _, metadata in ipairs(available) do
    if not knownSet[metadata.id] then
      local pdf = GetStatement(accounts[1], metadata.id)
      if type(pdf) ~= "string" or not isPdfResponse(pdf) then
        return pdf or "Shareview: Statement-Download ohne PDF."
      end
      local filename = metadata.name:gsub("[^%w%-_ ]", "") .. ".pdf"
      local year, month, day = metadata.periodEnd:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
      if not year then
        return "Shareview: Statement-Datum fehlt für " .. tostring(metadata.id)
      end
      local creationDate = os.time({
        year = tonumber(year),
        month = tonumber(month),
        day = tonumber(day),
        hour = 12
      })
      statements[#statements + 1] = {
        pdf = pdf,
        identifier = metadata.id,
        name = metadata.name,
        filename = filename,
        creationDate = creationDate,
        timezone = "Europe/London",
        account = accounts[1]
      }
    end
  end

  table.sort(statements, function(left, right)
    return left.creationDate > right.creationDate
  end)
  return {statements = statements}
end

function EndSession()
  -- MoneyMoney ruft GetAvailableStatements/GetStatement nach EndSession auf.
  persistShareviewSessionCookies()
  session.pendingUsername = nil
  session.pendingPassword = nil
  session.awaitingDob = nil
  session.awaitingMfa = nil
  session.mfaHtmlString = nil
  session.holdingsHtmlString = nil
end

