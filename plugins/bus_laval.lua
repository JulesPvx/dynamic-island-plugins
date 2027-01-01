-- @name Bus de Laval (TUL)
-- @description Les prochains bus de l'arrêt le plus proche, en temps réel. Votre position reste sur le téléphone.
-- @author JulesPvx
-- @version 2.9
-- @icon <svg viewBox="0 0 24 24">
--   <path d="M4 16c0 .88.39 1.67 1 2.22V20c0 .55.45 1 1 1h1c.55 0 1-.45 1-1v-1h8v1c0 .55.45 1 1 1h1c.55 0 1-.45 1-1v-1.78c.61-.55 1-1.34 1-2.22V6c0-3.5-3.58-4-8-4s-8 .5-8 4v10zm3.5 1c-.83 0-1.5-.67-1.5-1.5S6.67 14 7.5 14s1.5.67 1.5 1.5S8.33 17 7.5 17zm9 0c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5zm1.5-6H6V6h12v5z"/>
-- </svg>
-- @access network:api.okina.fr, location

-- Données ouvertes du réseau TUL et de la région Pays de la Loire, sous licence ODbL (transport.data.gouv.fr) :
-- les arrêts avec leur position, et les passages. Ceux-ci ne contiennent que les bus déjà en route.
-- La position du téléphone est comparée ici à celle des arrêts. Le service ne reçoit que le numéro d'un quai.

local URL = "https://api.okina.fr/gateway/pdl/realtime/anshar/ws/services"
local NO_BUS = "Aucun bus en route pour l'instant"
local PAUSE = 35 -- le service accepte environ une demande toutes les 30 secondes
local DAYS = { "Lundi", "Mardi", "Mercredi", "Jeudi", "Vendredi", "Samedi", "Dimanche" }
local MARGIN = 60 -- en mètres, pour ne pas hésiter entre deux arrêts, ni au bord de la distance choisie
local VAGUE = 500 -- une position moins précise, en mètres, ne dit pas quel arrêt est le plus proche
local PATIENCE = 120 -- en secondes, sans position avant d'oublier l'arrêt
local QUIET = 15 * 60 -- en secondes, sans revenir à un arrêt où aucun bus n'est annoncé
local MAX_QUIET = 4 -- arrêts sans bus, avant de ne plus en essayer d'autres
local NEIGHBOUR = 400 -- en mètres, jusqu'à un autre arrêt quand rien n'est masqué loin des arrêts
local SPEED = 25 -- en mètres par seconde, pour savoir quand relire la position
local FAR_PAUSE = 600 -- en secondes, sans relire la position
local SLEEP = 300 -- en secondes, entre deux demandes quand l'écran est éteint
local COLORS, DIRECTIONS, STOPS -- à la fin du fichier

-- @param days les jours choisis, aucun pour tous
local function isChosenDay(days, day)
	for _, name in ipairs(days) do
		if name == day then return true end
	end
	return #days == 0
end

local function stopNames()
	local names = {}
	for name in ("\n" .. STOPS):gmatch("\n([^\n=]+)=") do names[#names + 1] = name end
	return names
end

local function directionsOf(line) return ("\n" .. DIRECTIONS):match("\n" .. line .. "=([^\n]+)") or "" end

-- Les bus des quais d'un arrêt : leur ligne, leur direction, leur quai et leur nom, comme "A → Bozées"
local function busesOf(quays)
	local all = {}
	for quay, codes in quays:gmatch("(%d+):(%S+)") do
		for line, index in codes:gmatch("(%w+)%.(%d+)") do
			local direction = ""
			for each in directionsOf(line):gmatch("[^;]+") do
				index = index - 1
				if index == 0 then direction = each end
			end
			all[#all + 1] = { line = line, direction = direction, quay = quay, name = line .. " → " .. direction }
		end
	end
	return all
end

local function busesAt(name)
	local from = ("\n" .. STOPS):find("\n" .. name .. "=", 1, true)
	return from and busesOf(STOPS:match("=([^\n]+)", from)) or {}
end

-- Les bus de l'arrêt choisi, ou de tout le réseau pour l'arrêt le plus proche
local function busNames()
	local names, known = {}, {}
	local function add(name)
		if not known[name] then names[#names + 1] = name end
		known[name] = true
	end
	if settings.nearest then
		for line, directions in DIRECTIONS:gmatch("([^\n=]+)=([^\n]+)") do
			for direction in directions:gmatch("[^;]+") do add(line .. " → " .. direction) end
		end
	else
		for _, bus in ipairs(busesAt(settings.stop)) do add(bus.name) end
	end
	table.sort(names)
	return names
end

-- Les bus choisis, par nom. @return aussi s'il y en a
local function chosenBuses()
	local chosen = {}
	for _, name in ipairs(settings.buses) do chosen[name] = true end
	return chosen, #settings.buses > 0
end

-- @return les arrêts où passe un des bus choisis, ou tous, puis tous les arrêts
local function placesToWait()
	local all, served, chosen, hasChoice = {}, {}, chosenBuses()
	for name, latitude, longitude, quays in ("\n" .. STOPS):gmatch("\n([^\n=]+)=([%d.]+),(-?[%d.]+) ([^\n]+)") do
		local place = { name = name, latitude = tonumber(latitude), longitude = tonumber(longitude) }
		all[#all + 1] = place
		local isServed = false
		for _, bus in ipairs(hasChoice and busesOf(quays) or {}) do isServed = isServed or chosen[bus.name] end
		if isServed then served[#served + 1] = place end
	end
	-- Des bus qui n'existent plus ne comptent pas.
	return #served > 0 and served or all, all
end

-- Les réglages, sans ceux qui ne servent à rien avec le choix actuel
local function settingsToShow()
	local all = {}
	local isComplete = true
	local function add(isUseful, setting)
		setting.isUseful = isUseful
		all[#all + 1] = setting
		isComplete = isComplete and settings and settings[setting.key] ~= nil
	end
	local current = settings or {}
	local days = current.days or {}

	add(true, { key = "nearest", type = "boolean", label = "Suivre l'arrêt le plus proche", default = true })
	add(not current.nearest, { key = "stop", type = "choice", label = "Arrêt", options = stopNames, default = "Gare SNCF" })
	add(true, { key = "hideFar", type = "boolean", label = "Masquer loin des arrêts", default = true })
	add(current.hideFar, {
		key = "distance", type = "number", label = "Masquer à partir de",
		min = 100, max = 1500, step = 100, unit = "m", default = 400
	})
	add(true, { key = "buses", type = "choices", label = "Bus", options = busNames, placeholder = "Tous" })
	add(true, {
		key = "minutes", type = "number", label = "Afficher avant le passage",
		min = 5, max = 30, step = 5, unit = "min", default = 20
	})
	add(true, { key = "days", type = "choices", label = "Jours", options = DAYS, placeholder = "Tous les jours" })
	add(true, { key = "perDay", type = "boolean", label = "Heures différentes selon le jour", default = false })
	add(not current.perDay, { key = "hours", type = "hours", label = "Heures", placeholder = "Toute la journée" })
	for index, day in ipairs(DAYS) do
		add(current.perDay and isChosenDay(days, day), {
			key = "hours" .. index, type = "hours", label = day, placeholder = "Toute la journée"
		})
	end

	-- Au premier démarrage, l'application a besoin de tous les réglages pour connaître leurs valeurs par défaut.
	if not isComplete then return all end
	local shown = {}
	for _, setting in ipairs(all) do
		if setting.isUseful then shown[#shown + 1] = setting end
	end
	return shown
end

-- L'application relit les réglages après chaque changement : ils sont calculés à ce moment-là.
function getConfig()
	return setmetatable({}, {
		__index = function(_, key) return key == "settings" and settingsToShow() or nil end
	})
end

local stop -- l'arrêt suivi, nil s'il n'y en a pas
local places -- les arrêts à comparer à la position
local here -- le plus proche d'entre eux, nil s'ils sont tous trop loin
local quietUntil = {} -- par nom, les arrêts sans bus annoncé
local isFar -- loin de tous les arrêts, nil tant que la position n'est pas connue
local locatedAt, nextLocate = 0, 0
local usedDistance
local quays -- les quais à suivre, un par sens
local wanted -- les bus à montrer, par quai
local buses, asked, nextAsk, nextQuay, shownFrom
local hadBuses = false -- à la dernière réponse de cet arrêt
local lastAsk = 0
local usedSettings
local takesAll -- aucun bus choisi
local hiddenUntil = 0

local function useStop(name)
	stop, quays, wanted = name, {}, {}
	buses, asked, nextQuay, hadBuses = {}, 0, 1, false
	-- Un nouvel arrêt attend son tour comme les autres.
	nextAsk = lastAsk + PAUSE
	if not stop then return end

	local all, chosen, hasChoice = busesAt(stop), chosenBuses(), false
	-- Un choix fait pour un autre arrêt ne compte pas.
	local directions = {}
	for _, bus in ipairs(all) do
		hasChoice = hasChoice or chosen[bus.name]
		local key = bus.quay .. bus.line
		directions[key] = (directions[key] or 0) + 1
	end
	takesAll = not hasChoice
	for _, bus in ipairs(all) do
		bus.isOnly = directions[bus.quay .. bus.line] == 1
		if takesAll or chosen[bus.name] then
			if not wanted[bus.quay] then
				wanted[bus.quay] = {}
				quays[#quays + 1] = bus.quay
			end
			table.insert(wanted[bus.quay], bus)
		end
	end
end

local function readSettings()
	if settings.distance ~= usedDistance then usedDistance, nextLocate = settings.distance, 0 end
	local key = tostring(settings.nearest) .. tostring(settings.hideFar) .. settings.stop .. "|" .. table.concat(settings.buses, "|")
	if key == usedSettings then return end
	usedSettings = key
	hiddenUntil, shownFrom, locatedAt, nextLocate = 0, os.time(), 0, 0
	here, isFar, quietUntil = nil, nil, {}
	local served, all = placesToWait()
	places = settings.nearest and served or all
	useStop(not settings.nearest and settings.stop or nil)
end

-- En mètres. La Terre est plate à cette échelle.
local function distanceTo(place, position)
	local north = place.latitude - position.latitude
	local east = (place.longitude - position.longitude) * math.cos(math.rad(position.latitude))
	return math.sqrt(north * north + east * east) * 111195
end

-- @return la position si elle est assez précise, ou nil et pourquoi elle manque
local function readPosition()
	local position, reason = bridge.location()
	if position and (position.accuracy or 0) > VAGUE then return nil, "vague" end
	return position, reason
end

local function nearestTo(position)
	local nearest
	for _, place in ipairs(places) do
		place.distance = distanceTo(place, position)
		if not nearest or place.distance < nearest.distance then nearest = place end
	end
	return nearest
end

local function isQuiet(place, now) return now < (quietUntil[place.name] or 0) end

-- L'arrêt le plus proche où des bus peuvent venir : une place peut en avoir plusieurs, dont un sans bus.
-- @return le plus proche de tous quand ses voisins n'ont pas de bus non plus
local function usefulNear(nearest, now)
	if not isQuiet(nearest, now) then return nearest end
	local reach = settings.hideFar and settings.distance or nearest.distance + NEIGHBOUR
	local best, count = nil, 0
	for _, place in ipairs(places) do
		if place.distance <= reach then
			if isQuiet(place, now) then
				count = count + 1
			elseif not best or place.distance < best.distance then
				best = place
			end
		end
	end
	return count < MAX_QUIET and best or nearest
end

-- Loin de tout, la position n'est relue qu'après le temps qu'il faut au moins pour arriver.
local function pauseLocation(position, meters, now)
	nextLocate = math.min(position.time or now, now) + math.min(meters / SPEED, FAR_PAUSE)
end

-- Suit l'arrêt le plus proche. @return pourquoi la position manque, ou nil
local function followPosition(now)
	if not here and now < nextLocate then return end
	local position, reason = readPosition()
	if not position then
		if here and now > locatedAt + PATIENCE then
			here = nil
			useStop(nil)
		end
		return reason
	end

	locatedAt = now
	local nearest = usefulNear(nearestTo(position), now)
	local limit = settings.hideFar and settings.distance or math.huge
	local isUseful = here and (not isQuiet(here, now) or isQuiet(nearest, now))
	if isUseful and here.distance <= math.min(nearest.distance, limit) + MARGIN then return end
	local last = here
	here = nearest.distance <= limit and nearest or nil
	if not here then pauseLocation(position, nearest.distance - limit, now) end
	if here ~= last then useStop(here and here.name) end
end

-- Pour un arrêt fixe : loin de tous les arrêts, par exemple dans une autre ville
local function isFarAway(now)
	if isFar and now < nextLocate then return true end
	local position, reason = readPosition()
	if position then
		local meters = nearestTo(position).distance - settings.distance
		isFar = meters > (isFar == false and MARGIN or 0)
		if isFar then pauseLocation(position, meters, now) end
	elseif reason == "permission" or reason == "off" then
		-- Sans position, l'arrêt fixe reste affiché.
		isFar = false
	end
	if isFar == nil then return now < shownFrom + 40 end
	return isFar
end

local function startsWith(text, start) return text:sub(1, #start) == start end

local function isWanted(quay, line, target)
	-- Personne n'attend un bus qui s'arrête là.
	if target == stop then return false end
	if takesAll then return true end
	-- Un nom inconnu, par exemple un bus qui s'arrête avant : le quai dit dans quel sens il va.
	local isKnown = (";" .. directionsOf(line) .. ";"):find(";" .. target .. ";", 1, true)
	for _, bus in ipairs(wanted[quay]) do
		local isSame = startsWith(target, bus.direction) or startsWith(bus.direction, target)
		if bus.line == line and (isSame or bus.isOnly and not isKnown) then return true end
	end
	return false
end

-- "2026-12-27T12:42:37+01:00" en secondes, comme os.time()
local function seconds(date)
	local y, m, d, h, min, s, zone = date:match("(%d+)-(%d+)-(%d+)T(%d+):(%d+):(%d+)[%d.]*(.*)")
	if not y then return nil end
	y, m = tonumber(y), tonumber(m)
	if m <= 2 then y, m = y - 1, m + 12 end
	local days = 365 * y + math.floor(y / 4) - math.floor(y / 100) + math.floor(y / 400)
		+ math.floor((153 * (m - 3) + 2) / 5) + d - 719469
	local sign, zoneHours, zoneMinutes = zone:match("([+-])(%d+):(%d+)")
	local offset = sign and (zoneHours * 3600 + zoneMinutes * 60) * (sign == "-" and -1 or 1) or 0
	return days * 86400 + h * 3600 + min * 60 + s - offset
end

local REQUEST = [[<S:Envelope xmlns:S="http://schemas.xmlsoap.org/soap/envelope/"><S:Body>
<w:GetStopMonitoring xmlns:w="http://wsdl.siri.org.uk" xmlns:s="http://www.siri.org.uk/siri">
<ServiceRequestInfo><s:RequestTimestamp>TIME</s:RequestTimestamp><s:RequestorRef>opendata</s:RequestorRef>
<s:MessageIdentifier>1</s:MessageIdentifier></ServiceRequestInfo>
<Request version="2.0:FR-IDF-2.4"><s:RequestTimestamp>TIME</s:RequestTimestamp>
<s:MessageIdentifier>1</s:MessageIdentifier><s:MonitoringRef>MOBIITI:Quay:QUAY</s:MonitoringRef></Request>
<RequestExtension/></w:GetStopMonitoring></S:Body></S:Envelope>]]

local function ask(quay)
	local body = REQUEST:gsub("TIME", os.date("!%Y-%m-%dT%H:%M:%SZ")):gsub("QUAY", quay)
	lastAsk = os.time()
	local answer = bridge.http{
		url = URL, method = "POST", body = body,
		headers = { ["Content-Type"] = "text/xml; charset=utf-8", SOAPAction = "GetStopMonitoring" }
	}
	if not answer or answer.status ~= 200 then
		print("Pas de réponse", answer and answer.status or "")
		return false
	end

	local found = {}
	for visit in answer.body:gmatch("<MonitoredStopVisit.->(.-)</MonitoredStopVisit>") do
		local function value(name) return visit:match("<" .. name .. "[^>]*>([^<]+)<") end
		local planned = seconds(value("AimedDepartureTime") or value("AimedArrivalTime") or "")
		local time = seconds(value("ExpectedDepartureTime") or value("ExpectedArrivalTime") or "") or planned
		local isCancelled = value("DepartureStatus") == "cancelled" or value("ArrivalStatus") == "cancelled"
		local line = (value("LineRef") or ""):match("Line:(%w+)") or "?"
		local target = value("DestinationName") or ""
		if time and isWanted(quay, line, target) and not isCancelled then
			found[#found + 1] = { line = line, target = target, time = time, late = planned and time - planned or 0 }
		end
	end
	buses[quay] = found
	return true
end

-- Les bus à venir, le plus proche en premier
local function nextBuses(now)
	local all, limit = {}, settings.minutes * 60
	for _, found in pairs(buses) do
		for _, bus in ipairs(found) do
			if bus.time > now - 20 and bus.time <= now + limit then all[#all + 1] = bus end
		end
	end
	table.sort(all, function(a, b) return a.time < b.time end)
	return all
end

-- @param day 1 pour lundi. @return ses heures, vides pour toute la journée, ou nil si ce jour n'est pas choisi
local function hoursOf(day)
	if not isChosenDay(settings.days, DAYS[day]) then return nil end
	return settings.perDay and settings["hours" .. day] or settings.hours
end

local function isShownNow()
	local date = os.date("*t", os.time())
	local now = string.format("%02d:%02d", date.hour, date.min)
	local today = (date.wday + 5) % 7 + 1
	local hours = hoursOf(today)
	if hours and #hours == 0 then return true end
	for _, range in ipairs(hours or {}) do
		local from, to = range:match("(.+)-(.+)")
		if now >= from and (now < to or from > to) then return true end
	end
	-- Les heures d'hier qui finissent après minuit
	for _, range in ipairs(hoursOf((today + 5) % 7 + 1) or {}) do
		local from, to = range:match("(.+)-(.+)")
		if from > to and now < to then return true end
	end
	return false
end

local function minutesTo(time, now) return math.max(0, math.floor((time - now) / 60)) end

local function wait(time, now)
	local minutes = minutesTo(time, now)
	return minutes == 0 and "Arrive" or minutes .. " min"
end

local function delay(bus)
	local minutes = math.floor(math.abs(bus.late) / 60 + 0.5)
	if minutes == 0 then return "À l'heure" end
	return minutes .. (bus.late > 0 and " min de retard" or " min d'avance")
end

-- La couleur d'une ligne, et celle d'un texte dessus
local function colorsOf(line)
	local color, onColor = ("\n" .. COLORS):match("\n" .. line .. "=(%x+),(%x+)")
	return "#" .. (color or "6D5A7A"), "#" .. (onColor or "FFFFFF")
end

local function text(value, size, color, isBold)
	return { type = "text", text = value, textSize = size, color = color or "white", bold = isBold or false }
end

local function row(gap, children) return { type = "row", gap = gap, children = children } end

local function column(gap, align, children) return { type = "column", gap = gap, align = align, children = children } end

local function badge(line, size, color, onColor)
	return {
		type = "box", width = #line > 2 and size * 2 or size, height = size, background = color, corner = size / 2,
		children = { text(line, math.floor(size * 0.55), onColor, true) }
	}
end

-- Le prochain bus, en grand
local function nextCard(bus, now)
	local color, onColor = colorsOf(bus.line)
	local minutes = minutesTo(bus.time, now)
	local names = column(0, "start", { text(bus.target, 18, onColor, true), text(delay(bus), 13, onColor) })
	names.flex = true
	local time = minutes == 0 and text("Arrive", 24, onColor, true)
		or column(0, "center", { text(minutes, 36, onColor, true), text("min", 13, onColor) })
	local card = row(12, { badge(bus.line, 40, onColor, color), names, time })
	card.background, card.corner, card.paddingX, card.paddingY = color, 24, 16, 12
	return card
end

local function laterRow(bus, now)
	local color, onColor = colorsOf(bus.line)
	local target = text(bus.target, 15)
	target.flex = true
	local line = row(12, { badge(bus.line, 28, color, onColor), target, text(wait(bus.time, now), 15, "white", true) })
	line.paddingX = 4
	return line
end

local function distanceText(meters)
	if meters < 995 then return math.floor(meters / 10 + 0.5) * 10 .. " m" end
	return (tostring(math.floor(meters / 100 + 0.5) / 10):gsub("%.", ",")) .. " km"
end

-- @param place l'arrêt montré : son nom, et sa distance si c'est le plus proche
local function screen(place, start, time, content)
	local distance = place.distance and " · à " .. distanceText(place.distance) or ""
	local name = text(place.name .. distance, 14, "muted", true)
	name.flex = true
	local hide = {
		type = "box", size = 28, corner = 14, background = "card",
		children = { { type = "icon", icon = "close", size = 16, color = "muted" } },
		onClick = function()
			hiddenUntil = os.time() + 30 * 60
			bridge.toast("Bus masqués pendant 30 minutes")
			island.hide()
		end
	}
	local header = row(8, { { type = "icon", icon = "bus", size = 18, color = "muted" }, name, hide })
	header.paddingX = 4
	table.insert(content.children, 1, header)
	content.type, content.gap, content.align = "column", 12, "start"
	-- Le début de l'île fermée n'a pas de marge.
	start = { type = "box", paddingX = 4, children = { start } }
	return { compactStart = start, compactEnd = text(time, 14, "white", true), expanded = content }, hide
end

local function busScreen(place, all, now)
	local content = { nextCard(all[1], now) }
	for index = 2, math.min(#all, 4) do content[index] = laterRow(all[index], now) end
	local color, onColor = colorsOf(all[1].line)
	return screen(place, badge(all[1].line, 24, color, onColor), wait(all[1].time, now), { children = content })
end

local function messageScreen(place, message)
	local words = text(message, 15)
	words.lines, words.paddingX = 3, 4
	local icon = { type = "box", size = 24, children = { { type = "icon", icon = "bus", size = 18 } } }
	return screen(place, icon, "–", { children = { words } })
end

local NO_POSITION = {
	permission = "Autorisez Dynamic Island à lire votre position, ou choisissez un arrêt fixe dans les réglages du script",
	off = "Activez la localisation du téléphone, ou choisissez un arrêt fixe dans les réglages du script",
	vague = "Votre position est trop imprécise : autorisez la position exacte, ou choisissez un arrêt fixe",
	unknown = "Votre position est introuvable pour l'instant"
}

-- L'arrêt des démos : celui des réglages, ou un exemple où passent les bus choisis
local function demoPlace()
	if not settings.nearest then return { name = settings.stop } end
	local all = placesToWait()
	local place = all[1] or { name = "Gare SNCF" }
	for _, each in ipairs(all) do
		if each.name == "Gare SNCF" then place = each end
	end
	return { name = place.name, distance = 120 }
end

-- Les bus de l'arrêt pour les démos : ceux qui sont choisis s'il y en a, et d'abord des lignes différentes
local function demoBuses(place)
	local all, chosen, hasChoice = busesAt(place.name), chosenBuses(), false
	for _, bus in ipairs(all) do hasChoice = hasChoice or chosen[bus.name] end
	local first, others, known = {}, {}, {}
	for _, bus in ipairs(all) do
		if not known[bus.name] and bus.direction ~= place.name and (chosen[bus.name] or not hasChoice) then
			local list = known[bus.line] and others or first
			list[#list + 1] = bus
			known[bus.name], known[bus.line] = true, true
		end
	end
	for _, bus in ipairs(others) do first[#first + 1] = bus end
	if #first == 0 then first[1] = { line = "A", direction = "Bozées" } end
	return first
end

-- Un exemple. @param times l'attente de chaque bus en minutes, late le retard du premier
local function demo(place, times, late)
	local known, all = demoBuses(place), {}
	for index, minutes in ipairs(times) do
		local bus = known[(index - 1) % #known + 1]
		all[index] = { line = bus.line, target = bus.direction, time = minutes * 60, late = index == 1 and late * 60 or 0 }
	end
	return busScreen(place, all, 0)
end

-- Les exemples montrés dans les réglages. Leurs noms décident de leur ordre.
function getTestActivities()
	local place = demoPlace()
	local demos = {
		["Plusieurs bus"] = { demo(place, { 4, 9, 13, 18 }, 0) },
		["En retard"] = { demo(place, { 7, 16 }, 3) },
		["Arrivée"] = { demo(place, { 0, 11 }, 0) },
		["Pas de bus"] = { messageScreen(place, NO_BUS) }
	}
	if settings.nearest then
		demos["Sans position"] = { messageScreen({ name = "Arrêt le plus proche" }, NO_POSITION.permission) }
	end
	local shown = {}
	for name, made in pairs(demos) do
		local content, hide = made[1], made[2]
		hide.onClick = nil -- rien à masquer pour de vrai
		shown[name] = content
	end
	return shown
end

-- Écran éteint, personne ne regarde : le service est interrogé bien moins souvent.
local function canAsk(now)
	if now < nextAsk then return false end
	-- Les anciennes versions de l'app ne disent pas si l'écran est allumé.
	return not bridge.isScreenOn or bridge.isScreenOn() or now >= lastAsk + SLEEP
end

island.every(5, function()
	readSettings()
	local now = os.time()
	-- La position n'est pas lue quand rien n'est à montrer.
	if now < hiddenUntil or not isShownNow() then return island.hide() end

	if settings.nearest then
		local missing = followPosition(now)
		if not stop then
			-- Au début seulement. Une position peut prendre un moment, sauf quand elle n'est pas permise.
			local isCertain = missing == "permission" or missing == "off" or now >= shownFrom + 40
			if missing and isCertain and now < shownFrom + 90 then
				return island.show((messageScreen({ name = "Arrêt le plus proche" }, NO_POSITION[missing])))
			end
			return island.hide()
		end
	elseif settings.hideFar and isFarAway(now) then
		return island.hide()
	end
	local place = here or { name = stop }
	if #quays == 0 then
		return island.show((messageScreen(place, "Choisissez un autre arrêt dans les réglages")))
	end

	if canAsk(now) then
		local isAnswered = ask(quays[nextQuay])
		now = os.time()
		if isAnswered then
			asked = asked + 1
			nextQuay = nextQuay % #quays + 1
		end
		-- Moins souvent tant qu'aucun bus n'est en route.
		local hasBuses = #nextBuses(now) > 0
		local isCalm = asked >= #quays and not hasBuses
		nextAsk = now + (isCalm and not hadBuses and 90 or PAUSE)
		if hasBuses then
			hadBuses, quietUntil[stop] = true, nil
		elseif isCalm and isAnswered then
			-- Une réponse vide juste après des bus peut être une erreur du service : une autre le dira.
			if not hadBuses and not isQuiet(place, now) then quietUntil[stop] = now + QUIET end
			hadBuses = false
		end
	end

	local all = nextBuses(now)
	if #all > 0 then return island.show((busScreen(place, all, now))) end
	-- Au début seulement, pour montrer que le script fonctionne.
	if asked > 0 and now < shownFrom + 90 then
		return island.show((messageScreen(place, NO_BUS)))
	end
	island.hide()
end)

-- Produit par tools/lua/tul_stops.py : les couleurs et les directions de chaque ligne, puis
-- nom=latitude,longitude quai:ligne.direction
COLORS = [[
A=098F5A,FFFFFF
ALEO=6D5A7A,FFFFFF
B=DDAD3A,3A2239
C=4555A2,FFFFFF
D=8CCCC2,3A2239
E=F18B78,3A2239
F=104F4D,FFFFFF
G=AACAF9,3A2239
H=5F99FF,3A2239
I=AD3C1E,FFFFFF
J=7DD3AA,3A2239
K=F2673D,3A2239
L=F4D28E,3A2239
M=F2673D,3A2239
NCV=3A2239,FFFFFF
NOCT=6D5A7A,FFFFFF
STAD=6D5A7A,FFFFFF
STAG=6D5A7A,FFFFFF
Z1=6D5A7A,FFFFFF
Z2=6D5A7A,FFFFFF
Z3=6D5A7A,FFFFFF
Z4=6D5A7A,FFFFFF
Z5=6D5A7A,FFFFFF
]]

DIRECTIONS = [[
A=Bozées;Tassigny
ALEO=Aller;Retour
B=Aquabulle;Jaunaie
C=Golf;Volney
D=Espace Mayenne;Faluéres;Gare TUL
E=Halage;Loges
F=Mermoz;Plessis
G=Orée du Bois;Saint Roch
H=Carterie;Marais
I=Chatelier;Rochers
J=Gare routière SNCF;Rue du Maine 1
K=Haie;Saint-Nicolas
L=Cité Admistrative;Tassigny
M=Perrine;Tassigny
NCV=Macé;Place de Hercé
NOCT=Aller
STAD=Retour
STAG=Retour
Z1=Aller;Retour
Z2=Aller;Retour
Z3=Aller;Retour
Z4=Aller;Retour
Z5=Aller;Retour
]]

STOPS = [[
11 NOV Jarry=48.0701,-0.7714 26733:G.1,Z3.2,Z4.2
11 NOV Les Halles=48.0716,-0.7723 34764:A.2 34765:B.2
11 Novembre Verdun=48.0705,-0.7725 26028:A.1,B.1,E.1,F.2,H.2,NCV.1,Z1.1,Z2.2
11 novembre - Cambrai=48.0720,-0.7729 26128:C.1,D.1,G.2,NCV.1,Z1.2
11 novembre - Gare TUL=48.0717,-0.7734 26012:C.2,D.2,E.2,F.1,G.1,H.1,I.1,J.2,NCV.2,NOCT.1,Z3.2 26014:Z2.2,Z4.2
11 novembre - Jarry=48.0703,-0.7714 26366:G.2,Z1.2,Z3.1,Z3.2,Z4.2
41 Rue de Verdun=48.1150,-0.9638 26816:Z5.1 28134:Z5.2
42 RT=48.0762,-0.7860 26001:A.1,M.1 26002:A.2,M.2
8 Mai=48.0684,-0.7906 26083:B.1,L.2,M.2
Abri Fourmillon=48.1096,-1.0242 38526:ALEO.1,ALEO.2,Z5.2 38531:Z5.1
Abribus Chantepie=48.0607,-0.9359 26666:Z5.1 26838:Z5.2
Acacias=48.0715,-0.6970 26267:F.2 26268:F.1
Acambon=48.0783,-0.7745 35086:D.1
Ader=48.0785,-0.7516 26435:H.1,K.2 26436:H.2,K.1
Alain Gerbault=48.0610,-0.7480 28130:Z2.2,Z3.2,Z4.2
Alexandrie=48.0759,-0.8091 26317:F.2 26318:F.1
Alma=48.0741,-0.7625 26099:B.1,E.1,I.2 26100:B.2,E.2,I.1
Alvéole Haut Bourg=48.1041,-0.8699 26823:Z5.1 28140:Z5.2
Alvéole Super U=48.1594,-0.9683 26825:Z5.1,Z5.2
Angenoises=48.0755,-0.6995 26456:I.1 26457:I.2
Anjou=47.9862,-0.7825 26741:Z4.1,Z4.2
Anvers=48.0653,-0.7662 26154:D.2 26155:D.1
Apollinaire=48.0835,-0.7787 26162:D.2,D.3 26163:D.1
Aquabulle=48.0890,-0.7655 26069:B.2
Archives=48.0714,-0.7608 26429:H.1,J.2,Z2.1 26430:H.2,J.1,Z2.2
Armand=48.0661,-0.8095 26404:H.1 26405:H.2
Artois=48.0661,-0.8219 26444:H.1 26445:H.2
Auberge=48.0489,-0.8705 26754:Z4.1,Z4.2
Aubrac=48.0610,-0.7598 26663:L.1 26665:L.2
Aubépin=48.0271,-0.7733 26385:G.2 26386:G.1
Auriol=48.0594,-0.7882 26041:B.2 26042:B.1
Avesnières=48.0602,-0.7636 26377:G.2,Z1.2 26378:G.1
Baclerie=48.0647,-0.7612 25978:A.1,D.1 25979:A.2,D.2,Z3.1
Balzac=48.0551,-0.7503 26197:D.1 26198:D.2
Barbé=48.0731,-0.7337 26279:F.1,I.1 26280:F.2,I.2
Bas Plessis=48.0873,-0.6501 26452:I.2,Z2.1,Z2.2 26453:I.1,Z2.1,Z2.2
Bas des Bois=48.0531,-0.7633 26356:G.2 26357:G.1
Basse Juberdière=48.0840,-1.0178 26849:Z5.1,Z5.2
Batellerie=48.0918,-0.7769 26379:G.2 26380:G.1
Bearn=48.0614,-0.7703 26230:E.1 26231:E.2
Beauchêne=48.0762,-0.8234 26320:F.2 26321:F.1
Beausoleil=48.0664,-0.8307 26440:H.2 26441:H.1
Beck=48.0610,-0.7551 26181:D.2,K.2 26182:D.1,K.1
Becquerel=48.0847,-0.7413 26503:K.1 26504:K.2
Bel Air=47.9891,-0.7129 26802:Z3.1,Z3.2
Bellevue=48.0790,-0.7633 26246:E.1 26247:E.2
Berlin=48.0569,-0.7380 25998:A.1
Berry=48.0661,-0.8190 26448:H.2 26449:H.1
Berthelot=48.0864,-0.7512 26413:H.1 26414:H.2
Bessières=48.0618,-0.7499 25989:A.1 25990:A.2
Bienvenu=48.0772,-0.7528 26087:B.1,H.2,K.1 26088:B.2,H.1,K.2
Blancherie=48.0526,-0.7931 26245:Z4.1 35087:E.1,M.2 35088:E.2,M.1
Blardières=48.0533,-0.7490 26177:D.1 26178:D.2
Blum=48.0650,-0.7948 26079:B.2,C.2 26080:B.1,C.1
Boisseau=48.0767,-0.8303 26275:F.1 26276:F.2
Boissel=48.0635,-0.7596 26037:A.1,Z3.2 26038:A.2
Bonaparte=48.0636,-0.7534 26211:D.2 26212:D.1
Bootz=48.0776,-0.7696 26364:G.2 26365:G.1
Bordagers=48.0963,-0.7755 26367:G.2 26368:G.1
Boston=48.0664,-0.8044 26307:F.1,H.1 26308:F.2,H.2
Boudet=48.0627,-0.7636 26156:D.2 26157:D.1
Boudières=48.1037,-0.8780 26835:Z5.2
Bouessays=48.0694,-0.7220 26720:Z2.1 35101:Z2.2
Bourg=48.0334,-0.7048 26798:Z3.1 26799:Z3.2
Bourgogne=48.0652,-0.8290 26437:H.2 26438:H.1
Bourienne=48.0210,-0.7700 26361:G.2 26362:G.1
Bozées=48.0549,-0.7369 26026:D.2 26027:A.2,D.1
Bretagne=48.0985,-0.7918 26125:C.1,C.2
Britais=48.0710,-0.7771 25999:A.2,I.1 26000:A.1,I.2
Brossolette=48.0616,-0.7953 26075:B.1 26076:B.2
Brune=48.0570,-0.7449 25996:A.1,K.2 25997:A.2,K.1
Buffon=48.0920,-0.7477 26495:K.2
Buron=48.0724,-0.7641 26070:B.2,E.2,I.1 26071:B.1,E.1,I.2
CFA L.Gaston Lesnard=48.0569,-0.7953 26738:Z1.2,Z4.2
CMA=48.0540,-0.7405 25993:A.1 25994:A.2
Caillerie=48.0774,-0.6951 26293:F.1 26294:F.2
Calvaire=48.0014,-0.8115 26740:Z4.1,Z4.2
Camus=48.1255,-0.7121 26396:H.1 26397:H.2
Car. La Guilleraie=48.1423,-0.9933 26827:Z5.1,Z5.2
Car.Basse Valonnière=48.0616,-0.9051 32155:Z5.1,Z5.2
Carie=48.0896,-0.6641 26469:I.2,Z2.2 26470:I.1,Z2.1
Carmel=48.0802,-0.7624 26222:E.1 26223:E.2
Carrés=48.0802,-0.7573 26067:B.1 26068:B.2,STAD.1,STAG.1
Carteries=48.0638,-0.8397 26428:H.2
Cassin=48.0649,-0.8016 26150:C.2 26151:C.1
Cathédrale=48.0674,-0.7739 26234:E.1,NCV.1 26235:E.2,NCV.2
Centre Universitaire=48.0857,-0.7567 26043:B.1,H.2 26044:B.2,H.1
Cerdan=48.0774,-0.7768 26188:D.2,D.3
Chambrouillère=48.0769,-0.7180 26287:F.2 26288:F.1
Chantemerle=48.0312,-0.7617 26363:G.1
Chanterelles=48.1037,-0.7941 26384:G.2
Charles de Gaulle=48.0766,-0.7118 38529:F.2 38530:F.1
Charmilles=48.1005,-0.7797 26141:C.1 26142:C.2
Chasseurs=48.0947,-0.7924 26140:C.1,C.2
Chatelier=48.0734,-0.8499 26468:I.2
Chopin=48.0842,-0.7772 26196:D.1,D.2,D.3
Châtaigneraie=48.0967,-0.7915 26139:C.1,C.2
Château d'Eau=48.0701,-0.7908 26084:B.1,F.2,I.2,L.1,M.2 26085:F.1,I.1,L.2
Château d'eau=48.0703,-0.7903 35093:M.1
Cimetière=48.0735,-0.7552 26392:H.2 26393:H.1
Cité Administrative=48.0625,-0.7548 26018:A.1,K.1 26019:A.2,K.2,L.2
Clairefontaine=48.1112,-1.0025 26831:ALEO.1,Z5.2 28136:ALEO.2,Z5.1
Clermont=48.0680,-0.7805 26108:C.1,H.2 26109:C.2,H.1
Clinique=48.1033,-0.7599 26148:C.2 26149:C.1
Colibri=48.0860,-0.7748 26113:C.1 26114:C.2
College F.Puech=48.0736,-0.7658 26739:Z2.1,Z2.2
Collège E. de Martonne=48.0820,-0.7809 26829:Z5.2
Collège J. Renard=48.0839,-0.7577 26650:Z1.2,Z2.2
Collège La Salle=48.0594,-0.7459 26717:Z1.2,Z2.1,Z2.2,Z3.1,Z3.2 26746:Z3.2,Z4.2
Collège Notre-Dame=48.1163,-1.0290 26812:ALEO.1,ALEO.2,Z5.1,Z5.2
Collège de Misedon=48.1148,-0.9716 26830:ALEO.2,Z5.1,Z5.2
Commanderie=48.0533,-0.7434 26201:D.2 26202:D.1
Concorde=48.0695,-0.8376 26394:H.1 26395:H.2,I.2
Cordeliers=48.0706,-0.7782 26105:B.2,C.2,E.2,F.1,H.1 26106:B.1,F.2
Cormier=48.0589,-0.7976 26146:C.2 26147:C.1
Cosec=48.0769,-0.8277 26285:F.2 26286:F.1
Coteaux de la Roche=48.0231,-0.8712 26760:Z4.1,Z4.2
Coubertin=48.0843,-0.7549 26051:B.1 26052:B.2
Courcelle=48.1324,-0.7519 26768:Z1.1,Z1.2 35096:Z1.2
Cousteau=48.0906,-0.7622 26055:B.2 26056:B.1
Couturière=48.1011,-0.7699 26601:C.1,C.2,Z1.2
Couturières Sud=48.1003,-0.7693 26527:Z1.1
Cyprès=48.1251,-0.7173 26415:H.1 26416:H.2
Cèdres=48.0272,-0.7715 26734:M.2 35094:M.1
Côteau de l'Ernée=48.1290,-0.7553 26770:Z1.1,Z1.2
Dacterie=48.0616,-0.7753 26219:E.2 26220:E.1
De Gavre=48.0742,-0.7704 26369:G.1 26370:G.2
Destriers=48.0956,-0.7938 26129:C.1,C.2
Du Guesclin=48.0728,-0.7949 28448:L.2 28449:L.1
Dunkerque=48.0697,-0.8325 26419:H.1,I.1,J.2 26420:F.1,H.2,I.2,J.1
Ecole Publique Jules Ferry=48.1124,-1.0252 27330:ALEO.1,ALEO.2 27331:ALEO.1,ALEO.2
Eglantine=48.0947,-0.7722 26337:G.2 26338:G.1
Eglise=48.1670,-1.0675 38520:ALEO.1,ALEO.2
Eglise Le Genest=48.0974,-0.8874 26828:Z5.1,Z5.2
Eglise Loiron=48.0596,-0.9353 26481:J.2 26482:J.1
Einstein=48.0898,-0.7587 26063:B.1 26064:B.2
Elva=48.0984,-0.7901 26137:C.1,Z1.2 26138:C.2,Z1.1
Epine=48.0597,-0.7675 26236:E.1,E.2
Esculape=48.0984,-0.7834 26382:G.1 26383:G.2
Espace Mayenne=48.0820,-0.7875 35085:D.2,D.3
Etang=48.0615,-0.6355 26788:Z2.1,Z2.2
Etoile=48.1185,-0.7127 26398:H.2 26399:H.1
Europe=48.0197,-0.8699 26759:Z4.1,Z4.2
Evêché=48.0659,-0.7748 26239:E.2,NCV.2 26240:E.1,Z4.1
Fabre=48.0804,-0.7654 26260:E.2 26261:E.1
Faidherbe=48.0673,-0.7489 26215:D.2,K.2 26216:D.1,K.1
Faluères=48.0609,-0.7374 26164:D.1
Faure=48.0763,-0.7724 26208:NCV.1
Faux=48.0732,-0.7013 26277:F.2 26278:F.1
Ferrié=48.0801,-0.7857 26160:D.1 26161:D.2,D.3
Feuillantines=48.0780,-0.8190 26315:F.1 26316:F.2
Feuillevay=48.0728,-0.9052 32150:Z5.1,Z5.2
Filature=48.0802,-0.7694 26341:G.2 26342:G.1
Fontaine=48.1239,-0.7088 26390:H.1 26391:H.2
Foucherie=48.0561,-0.7845 26258:E.1 26259:E.2
Frachon=48.0614,-0.7992 26120:C.1 26121:C.2
Frênes=48.0869,-0.6403 26792:Z2.1,Z2.2
Fuye=48.0799,-0.7933 26006:A.1,M.1 26007:A.2,M.2
Gare Routière SNCF=48.0760,-0.7594 26492:J.2,K.1,K.2
Gare SNCF=48.0758,-0.7607 26077:B.2,I.1 26078:B.1,I.2
Gasneries=48.0893,-0.6402 26786:Z2.1,Z2.2
Gaucherie=48.0814,-0.7788 26194:D.1 26195:D.2,D.3
Gauguin=48.1207,-0.7161 26409:H.2 26410:H.1
Gaulerie=48.0222,-0.8648 26761:Z4.1,Z4.2
Gendrie=48.0558,-0.7820 26241:E.2 26242:E.1
Gendron=48.0762,-0.6928 26309:F.1 26310:F.2
Genest=48.0757,-0.8368 26300:F.1 26301:F.2
Gennes=48.0884,-0.7549 26057:B.2 26058:B.1
Genêts=48.0777,-0.6457 26791:Z2.1,Z2.2
Glycines=48.0709,-0.7505 26498:K.2 26499:K.1
Goberie=48.0657,-0.8137 26411:H.1 26412:H.2
Golf=48.1143,-0.7470 26115:C.2
Grande Rue=48.0578,-0.6307 26790:Z2.1,Z2.2
Grands Prés=48.0990,-0.7465 26511:K.1,K.2
Grat=48.0684,-0.7620 25985:A.2,F.1,J.2,Z1.2,Z2.1,Z3.1 25986:A.1,F.2,Z3.2
Green=48.1160,-0.7531 26152:C.2 26153:C.1
Greffier=47.9957,-0.7147 26807:Z3.1,Z3.2
Grenoux=48.0809,-0.8039 26008:A.1,M.1 26009:A.2,M.2
Gruau=48.0686,-0.8082 26466:I.1 26467:I.2
Guesdon=48.0772,-0.7651 26256:E.2 26257:E.1
Guicheron=48.1002,-0.7374 26500:K.1 26501:K.2
Guynemer=48.0779,-0.7801 26190:D.1 26191:D.2,D.3
Gué d'Orger=48.0635,-0.7802 26224:E.1,L.2 26225:E.2,L.1
Guérambert=48.1228,-0.6836 26774:Z2.1,Z2.2
Haie=48.0980,-0.7283 26502:K.2
Halage=48.0835,-0.7706 26252:E.2,G.1 26253:G.2
Hameau=48.0543,-0.7658 26345:G.1 26346:G.2
Hardy=48.0791,-0.8038 26016:A.1,M.1 26017:A.2,M.2
Haut Chêne=48.0159,-0.8259 26753:Z4.1
Haut Domin=48.1541,-0.9714 26834:Z5.1,Z5.2
Haut Plessis=48.0865,-0.6462 26794:Z2.1,Z2.2
Haute Follis=48.0744,-0.7852 26464:I.1,M.1 26465:I.2,M.2
Hersent=48.0628,-0.7744 26243:E.1,L.2 26244:E.2,L.1
Heulot=48.0653,-0.7567 26205:D.1 26206:D.2
Hilard=48.0789,-0.7768 26159:D.2,D.3
Hoche=48.0758,-0.7732 26167:D.2,D.3,NCV.2
Horizon=48.1256,-0.6768 28131:Z2.2
Horizons=48.1256,-0.6768 26777:Z2.1
Hotel de ville=48.0708,-0.7736 25995:I.2,J.1
Huilerie=48.0369,-0.7114 26809:Z3.2
Hydouze=48.0643,-0.7669 26371:G.2,Z3.1,Z3.2,Z4.2 26372:G.1,Z2.2,Z3.2,Z4.2
Hôpital=48.0653,-0.7836 26095:B.1,C.1,H.2,M.2,Z4.1 26096:B.2,C.2,H.1,M.1,Z4.2
Immaculée Conception=48.0735,-0.7692 26716:Z1.2,Z2.1,Z2.2,Z3.1
Industrie=48.0734,-0.7508 26505:K.1 26506:K.2
Jameau=48.0600,-0.7645 28446:L.2 28447:L.1
Jaunaie=48.0549,-0.7906 26073:B.1,E.1,E.2,M.1,M.2,Z4.1,Z4.2
Jaunaie (P+R)=48.0546,-0.7908 26659:Z4.1,Z4.2
Jaurès=48.0650,-0.7913 26047:B.1,C.1,H.2 26048:B.2,C.2,H.1
Jeanne d'Arc=48.0768,-0.8345 26313:F.2 26314:F.1
Jourdan=48.0630,-0.7518 26022:A.2 26023:A.1
Juhel=48.0676,-0.8300 26407:H.2 26408:H.1
Kellermann=48.0594,-0.7465 26004:A.1 26005:A.2
L' Echangeur=48.1106,-0.7410 26406:H.1
L'Assy=48.0563,-0.9685 26487:J.2,Z5.1 26490:J.1,Z5.2
L'Aulne=48.0718,-0.8933 26851:Z5.1,Z5.2
La Cassée=48.0853,-1.0445 26842:Z5.1
La Chapelle du Chêne=48.0705,-0.9301 26485:J.1,J.2,Z5.1,Z5.2 32160:Z5.2
La Fuye=48.0690,-0.6598 26789:Z2.1,Z2.2
La Galeuchère=48.0626,-0.9924 26670:Z5.2 32152:Z5.1
La Giairie=48.1436,-1.0293 38516:ALEO.1,ALEO.2
La Loge=48.1226,-0.9503 28137:Z5.2
La Loge/D576=48.1229,-0.9504 26821:Z5.1
La Marairie=48.0717,-0.8969 32149:Z5.1,Z5.2
La Marcherie=48.1816,-1.0369 38514:ALEO.1,ALEO.2
La Marpaudière=48.1418,-0.8407 29300:Z1.1
La Monnerie=48.0563,-0.9522 26671:Z5.1 32154:Z5.2
La Méherie=48.1492,-1.0600 38525:ALEO.1
La Rodrie=48.0697,-1.0204 26493:J.2,Z5.2 26494:J.1,Z5.1
La Vionnière=48.0615,-1.0135 26839:Z5.2 32147:Z5.1
Lagrange=48.0777,-0.7712 26143:C.2 26144:C.1,D.1
Lamarck=48.0960,-0.7450 26507:K.2 26508:K.1
Lamennais=48.0567,-0.7976 26122:C.2 26123:C.1
Lande=48.0731,-0.6932 26283:F.1 26284:F.2
Lande Brûlée=48.1282,-0.6739 26775:Z2.2 26776:Z2.1
Landes=48.1028,-0.8373 28451:Z5.1,Z5.2
Laurain=48.0722,-0.7580 26402:H.1 26403:H.2
Lauriers=48.0672,-0.7588 26186:D.1,F.1,Z2.1 26187:D.2,F.2,Z2.2
Lavoir=48.0703,-0.7851 26097:B.2,F.1 26098:B.1,F.2
Le Bas Fay=48.1824,-1.0615 38517:ALEO.1,ALEO.2
Le Basser=48.0826,-0.7566 26101:B.1 26102:B.2
Le Bigon=48.1514,-1.0315 38521:ALEO.1,ALEO.2
Le Bobichais=48.1652,-1.0511 38518:ALEO.1,ALEO.2
Le Gage=48.1334,-1.0244 38522:ALEO.1
Le Ht Feil=48.1709,-1.0406 38515:ALEO.1,ALEO.2
Le Vivier=48.1340,-1.0238 38524:ALEO.2
Lenoir=48.0863,-0.7389 26496:K.2 26497:K.1
Les Auvais=48.0686,-0.6745 26787:Z2.1
Les Chênes Secs=48.1156,-0.8565 28141:Z5.2
Les Chênes Secs / RD30=48.1155,-0.8566 26826:Z5.1
Les Echantières=48.1457,-0.6678 28794:Z2.1 28795:Z2.2
Les Gortières=48.1582,-0.9870 38523:ALEO.1
Les Loges=48.0612,-0.8105 26264:E.1
Les Pavés=48.0781,-1.0285 26846:Z5.1,Z5.2
Libération=48.0695,-0.8291 26324:F.1,I.2 26325:I.1
Lohéac=48.0762,-0.7754 26207:NCV.1
Longeraie=48.0115,-0.6748 35407:Z3.1,Z3.2
Lot la Fontaine=48.1688,-0.9727 38519:ALEO.1,ALEO.2
Macé=48.0746,-0.7762 26170:D.2,D.3
Magenta=48.0755,-0.7618 26232:E.2 26233:E.1
Magnolias=48.0710,-0.6933 26269:F.2 26270:F.1
Maine=48.0711,-0.7008 26454:I.1 26455:I.2
Mairie=48.0724,-1.0141 26845:J.1,Z5.1 28453:J.2,Z5.2
Mairie Launay 1=48.1340,-1.0083 26815:Z5.1
Maison Neuve=48.1091,-0.7379 26446:H.2 26447:H.1
Malle=48.0690,-0.7970 26296:F.1,I.1 26297:F.2,I.2
Manet=48.0622,-0.8424 26439:H.1
Marais=48.1211,-0.7084 26427:H.1
Marollières=48.1300,-0.7738 26771:Z1.1,Z1.2
Marronniers=48.0758,-0.7510 26479:I.1,K.1 26480:I.2,K.2
Marteau=48.0710,-0.7693 26039:A.2,B.2,E.2,F.1,H.1,I.1 26040:A.1,B.1,E.1,F.2,H.2,I.2
Matisse=48.0835,-0.7730 26111:C.1 26112:C.2
Mazagran=48.0703,-0.7698 26192:D.2 26193:D.1,Z3.1
Mermoz=48.0713,-0.8293 28442:F.2
Meslerie=48.0676,-0.7875 26045:B.1,L.2,M.2 26046:B.2,L.1,M.1
Messmer=48.0573,-0.7664 26335:G.2 26336:G.1
Millénium=48.0735,-0.8090 26302:F.2 26303:F.1
Mondésir=48.0591,-0.7764 26226:E.1 26227:E.2
Mondésir / D115=48.1286,-0.9140 26820:Z5.2 28135:Z5.1
Montauciel=48.0272,-0.7355 26806:Z3.1
Montcroix=48.0779,-0.9751 26852:Z5.2 32153:Z5.1
Montesquieu=48.0546,-0.7421 25991:A.1 25992:A.2
Morandière=48.0905,-0.7362 26510:K.2
Morandières=48.0905,-0.7357 26509:K.1
Motte=48.0766,-0.7227 26322:F.2 26323:F.1
Moussays=48.0317,-0.9949 26847:Z5.1,Z5.2
Méline=48.0538,-0.7961 26248:E.1 26249:E.2
Ménarderie=48.0344,-0.8449 26751:Z4.1
Nantes=48.0701,-0.7808 26130:C.2,E.2,H.1,Z4.2
Nicole PEU=48.0544,-0.7866 35089:E.1 35090:E.2
Nobel=48.0718,-0.8245 28443:F.1
Octroi=48.0809,-0.7979 26029:A.1,M.1 26030:A.2,M.2
Orientales=48.0766,-0.8139 26331:F.2 26332:F.1
Ormes=48.0270,-0.7686 26729:M.2 35092:M.1
Orée du Bois=48.0272,-0.7780 26347:G.2
Papin=48.0812,-0.7480 26400:H.2,K.1 26401:H.1,K.2
Parc=48.0700,-0.8234 28441:F.1
Parc Cérès=48.0921,-0.7627 26107:B.1,B.2
Parc des Sports=48.0960,-0.7709 26358:G.1 26359:G.2
Parc du Plessis=48.1008,-0.8893 26819:Z5.1,Z5.2
Parking Jean Mace=48.0746,-0.7762 26513:NCV.2
Parking du Roussoir=48.1365,-0.9067 26813:Z5.1 32142:Z5.2
Paré=48.0743,-0.7068 26329:F.1 26330:F.2
Pasteur=48.0720,-0.8266 28439:F.1
Patton=48.0783,-0.7896 25987:A.2,M.2 25988:A.1,M.1
Pavement=48.0697,-0.7507 26183:D.2,F.2 26660:D.1,F.1,Z2.1
Peignerie=48.0222,-0.7621 26373:G.2 26374:G.1
Perrine=48.0240,-0.7604 26339:G.2,M.2 26340:G.1
Perruche=48.0252,-0.7660 26727:M.2 35091:M.1
Picasso=48.0657,-0.7991 26433:H.1 26434:H.2
Picouillère=48.0165,-0.6783 26808:Z3.1,Z3.2
Pierres=48.0717,-0.7168 26462:I.1,Z2.1 26463:I.2
Pignerie=48.0482,-0.7671 26381:G.1
Pillerie=48.0799,-0.7678 26254:E.1 26255:E.2
Pins=48.1231,-0.7196 26388:H.2 26389:H.1
Piscine=48.0646,-0.7506 26175:D.2,K.2 26176:D.1,K.1
Place Du Verger=48.1350,-0.7560 26766:Z1.1,Z1.2
Place de Hercé=48.0655,-0.7711 26512:NCV.1
Place de la Commune=48.0617,-0.7934 26061:B.1 26062:B.2
Place de la Tannerie=48.1621,-0.9720 26818:ALEO.1,ALEO.2,Z5.1,Z5.2
Place des Carreaux=48.1234,-0.6769 26778:Z2.1 26779:Z2.2 26780:Z2.2
Plan d'Eau=47.9979,-0.7125 26803:Z3.1,Z3.2
Plessis=48.0778,-0.6983 26271:F.1
Polyclinique=48.0585,-0.7865 26053:B.1,M.2 26054:B.2,M.1
Pommeraies=48.0790,-0.7544 26103:B.1 26104:B.2
Ponceau=48.0619,-0.7803 26237:E.1,L.2 26238:E.2,L.1
Pont Patry=48.0070,-0.8109 26748:Z4.1,Z4.2
Pont Vieux=48.0679,-0.7697 26375:G.1 26376:G.2
Pont de Paris=48.0746,-0.7536 26442:H.1 26443:H.2
Poste=48.0848,-0.6434 26450:I.2,Z2.1,Z2.2 26451:I.1,Z2.2
Poterie=48.0720,-0.8331 28438:F.1
Poupeliers=48.0740,-0.7823 26033:A.1,I.2 26034:A.2,I.1
Prairial=48.0931,-0.7745 26343:G.1 26344:G.2
Pressoir=48.0762,-0.7473 26473:I.1 26474:I.2
Primevères=48.0091,-0.8141 26752:Z4.1,Z4.2
Prise Roland=48.0313,-0.8081 26749:Z4.1,Z4.2 26758:Z4.2
Providence=48.0731,-0.7807 25982:A.2,I.1 25983:A.1,I.2
Préfecture=48.0711,-0.7662 26031:A.2,B.2,E.2,F.1,H.1,I.1 26032:A.1,B.1,E.1,F.2,H.2,I.2
Prés=48.0759,-0.7074 38527:F.2 38528:F.1
Québec=48.0624,-0.8006 26116:C.2 26117:C.1
Rabelais=48.0723,-0.6913 26291:F.1 26292:F.2
Ramon=48.0701,-0.7887 26086:B.2,L.1,M.1
Rastatt=48.0778,-0.7839 26203:D.2,D.3 26204:D.1
Rechignée=48.1107,-0.7750 26762:Z1.2 26763:Z1.1
Renard=48.0819,-0.7771 26171:D.2,D.3 26172:D.1
Renoir=48.0667,-0.8084 26311:F.1 26312:F.2
Ribaudières=48.0820,-0.7809 26199:D.1 26200:D.2,D.3
Riblay=48.0148,-0.7307 26797:Z3.1,Z3.2
Ridelleries=48.0712,-0.7635 26024:A.1,F.2,H.2,Z3.1,Z3.2 26025:A.2,F.1,H.1,J.2,Z2.1,Z3.2
Rochefort=48.0965,-0.7967 26145:C.1,C.2
Rocher=48.0657,-0.7812 26126:C.2,H.1,L.2,Z4.2 26127:C.1,H.2,L.1
Rochers=48.0796,-0.6388 26458:Z2.1,Z2.2 26459:I.1
Rosiers=48.0733,-0.6991 26326:F.1 26327:F.2
Rouesse=48.0584,-0.7953 26065:B.2 26066:B.1
Rougette=48.0613,-0.7694 28444:L.1 28445:L.2
Rouliers=48.0973,-0.7797 26354:G.2 26355:G.1
Rousseau=48.1191,-0.7220 26423:H.2 26424:H.1
Route d'Avesnières=48.0630,-0.7687 36873:Z4.1
Route de Mayenne=48.0903,-0.7495 26417:H.2 26418:H.1
Route de Montigné=47.9870,-0.7866 26757:Z4.1,Z4.2
Route de Port Brillet=48.1206,-0.9193 28133:Z5.1
Route de St-Ouen=48.1213,-0.9169 26822:Z5.2 28139:Z5.1
Route de Tours=48.0536,-0.7415 26165:D.1 26166:D.2
Route de la Triboullière=48.0538,-0.9173 35103:Z5.1
Route du Mans=48.0704,-0.7484 26304:F.1
Rue Du Bois=48.0968,-0.9599 26850:Z5.2 32158:Z5.1
Rue Du Centre=48.0997,-0.7903 26350:G.1 26351:G.2
Rue Du Maine=48.0349,-1.0268 26486:J.1,Z5.1
Rue Principale=48.1632,-0.6441 26781:Z2.1
Ruille Le G. - Mairie=48.0561,-0.9541 26489:J.1,Z5.2 26491:J.2,Z5.1
Ruisseaux=48.0707,-0.7762 26003:A.1,B.1,F.2,I.2
Régiments=48.0756,-0.7568 26049:B.1,I.2,K.1,K.2 26050:B.2,I.1
Saint-Benoît=48.0579,-0.7798 26262:E.2 26263:E.1
Saint-Exupéry=48.0728,-0.8316 28440:F.2
Saint-Germain=48.1031,-0.7922 26360:G.2
Saint-Isle=48.0835,-0.9119 32146:Z5.1
Saint-Julien=48.0679,-0.7685 26209:D.1,Z3.1 26210:D.2
Saint-Louis=48.0804,-0.7722 26133:C.1 26134:C.2
Saint-Martin=48.0704,-0.7826 26091:B.1,F.2,J.1 26092:B.2,F.1,J.2,Z4.2
Saint-Mélaine=48.0739,-0.7448 26475:I.1 26476:I.2
Saint-Nicolas=48.0558,-0.7426 26020:A.1 26021:A.2,K.1
Saint-Roch=48.1018,-0.7976 26387:G.1
Sainte-Catherine=48.0751,-0.7841 25980:A.1,I.2 25981:A.2,I.1
Sainte-Croix=48.0332,-0.7591 26348:G.1 26349:G.2
Salle des Fêtes=48.0006,-0.7163 26810:Z3.1,Z3.2
Salle des Fêtes La Brûlatte=48.0854,-0.9532 26530:Z5.1 32159:Z5.1,Z5.2
Salvador=48.0632,-0.7934 26093:B.1 26094:B.2
Sand=48.0732,-0.7888 26460:I.1,M.1 26461:I.2,M.2
Savoie=48.0667,-0.8256 26431:H.1 26432:H.2
Schuman=48.0637,-0.7978 26131:C.2 26132:C.1
Schweitzer=48.0739,-0.8348 26273:F.1 26274:F.2
Senelle=48.0685,-0.7546 26168:D.1,F.1 26169:D.2,F.2,Z2.2
Sergenterie=48.1702,-0.7336 26773:Z1.1
Souchu=48.0698,-0.7757 26124:C.1,E.1,H.2,NCV.1
Sources=48.0234,-0.7723 26352:G.1 26353:G.2
Square=48.0741,-0.7725 26118:C.2 26119:C.1,D.1,Z1.2
Stade=48.0589,-0.6329 26795:Z2.1,Z2.2
Stade Loiron=48.0589,-0.9417 26483:J.2,Z5.1 26484:J.1
Suhard=48.0686,-0.7788 26110:C.1,E.2,H.2
Sèze=48.0569,-0.7515 26173:D.2 26174:D.1
Tannerie=48.0063,-0.6678 26800:Z3.1
Tassigny=48.0785,-0.8010 26035:M.1 26036:A.1,L.1
Technopolis=48.0897,-0.7539 26089:B.1 26090:B.2
Terrain de Foot=48.1387,-0.9165 26832:Z5.1
Terrain des Sports=48.0339,-0.6969 26805:Z3.2 28132:Z3.1
Terrasses=48.0824,-0.6391 26471:I.1,Z2.2 26472:I.2,Z2.1
Tertre=48.0950,-0.9604 38054:Z5.1 38055:Z5.2
Thomas=48.0678,-0.8031 26305:F.2 26306:F.1
Théard=48.0793,-0.7799 26528:D.1 26529:D.2,D.3
Thévalles=48.0510,-0.7473 26179:D.1,Z3.1 26180:D.2,Z3.2
Tilleuls=48.1366,-0.7908 26764:Z1.1,Z1.2 26765:Z1.1,Z1.2
Touche Yvon=48.0767,-0.6508 26796:Z2.1,Z2.2
Touches=48.0849,-0.7477 26421:H.2,K.1 26422:H.1,K.2
Toutain=48.0810,-0.7997 25976:A.2,M.2 25977:A.1,M.1
Tribouillère=48.0696,-0.8081 26289:F.2 26290:F.1
Trohel=48.0598,-0.7693 26251:E.1,E.2
Trois Fontaines=48.0108,-0.8152 26743:Z4.1,Z4.2
Trémoille=48.0691,-0.7726 26221:E.2,NCV.2
Vaillant=48.0601,-0.7978 26081:B.2 26082:B.1
Valette=48.0662,-0.7836 26059:B.2,L.1,M.1 26060:B.1,L.2,M.2,Z4.1
Vaufleury=48.0647,-0.7782 26217:E.2 26218:E.1,Z4.1
Vert Buisson=48.0090,-0.6716 26801:Z3.1,Z3.2
Vicoin=48.0686,-0.8175 26477:I.2 26478:I.1
Victor=48.1140,-0.7167 26425:H.1 26426:H.2
Victoria=48.0807,-0.8086 25984:A.2 26526:A.1
Vignot=48.1301,-0.7511 26767:Z1.1,Z1.2
Volney=48.0558,-0.7986 26135:C.1,J.1 26136:J.2
]]
