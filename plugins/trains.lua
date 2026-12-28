-- @name Trains
-- @description Le tableau des départs de la gare où vous êtes, en direct. Votre position reste sur le téléphone.
-- @author JulesPvx
-- @version 2.4
-- @icon <svg viewBox="0 0 24 24">
--   <path d="M12 2c-4 0-8 .5-8 4v9.5C4 17.43 5.57 19 7.5 19L6 20.5v.5h2.23l2-2H14l2 2h2v-.5L16.5 19c1.93 0 3.5-1.57 3.5-3.5V6c0-3.5-3.58-4-8-4zM7.5 17c-.83 0-1.5-.67-1.5-1.5S6.67 14 7.5 14s1.5.67 1.5 1.5S8.33 17 7.5 17zm3.5-7H6V6h5v4zm2 0V6h5v4h-5zm3.5 7c-.83 0-1.5-.67-1.5-1.5s.67-1.5 1.5-1.5 1.5.67 1.5 1.5-.67 1.5-1.5 1.5z"/>
-- </svg>
-- @access network:api.trainnomade.fr, location

-- Données : SNCF (ODbL), via Train Nomade (trainnomade.fr), un site indépendant de la SNCF.
-- L'affichage en gare fait foi. Le service donne les trains des 3 prochaines heures, relevés toutes les 2 minutes.
-- La position du téléphone est comparée ici à celle des gares. Le service ne reçoit que le code des gares.

local URL = "https://api.trainnomade.fr/gare/"
local ALL_TRAINS = "https://api.trainnomade.fr/sncf.json" -- avec tous leurs arrêts, lu seulement quand il le faut
local PAUSE = 60 -- le rythme demandé par le service
local STOPS_AGE = 120 -- en secondes, avant de relire les arrêts
local MAX_CODES = 4 -- par demande
local MAX_DESTINATIONS = 3
local DAYS = { "Lundi", "Mardi", "Mercredi", "Jeudi", "Vendredi", "Samedi", "Dimanche" }
local KINDS = { "TGV", "Grande ligne", "TER", "Banlieue", "Tram-train", "Car" }
local IN_STATION, NEARBY, ALWAYS = "En gare", "À proximité", "Toujours"
local ON_TOUCH, NEVER = "Au toucher", "Jamais"
local PATIENCE = 120 -- en secondes, sans position avant d'oublier la gare
local SPEED = 50 -- en mètres par seconde, pour savoir quand relire la position
local FAR_PAUSE = 600 -- en secondes, sans relire la position
local SLEEP = 300 -- en secondes, entre deux demandes quand l'écran est éteint
local STATIONS -- à la fin du fichier

-- Les couleurs des tableaux des gares, bleu pour les départs et vert pour les arrivées, ou celles de l'île
local BOARD = {
	departures = { header = "#081C47", rows = { "#0F2F73", "#0A2560" } },
	arrivals = { header = "#06382A", rows = { "#0B5A43", "#084A37" } },
	text = "#FFFFFF", details = "#C9D6F2", time = "#FFE14D", late = "#FFB02E", cancelled = "#FF9C8F", button = "#FFFFFF", onButton = "#0A2560"
}
local ISLAND = {
	departures = { rows = {} }, arrivals = { rows = {} },
	text = "white", details = "muted", time = "white", late = "yellow", cancelled = "red", button = "white", onButton = "black"
}

local places, placeByName, nameByCode, names -- les gares, lues une seule fois

local function readStations()
	if places then return end
	places, placeByName, nameByCode, names = {}, {}, {}, {}
	for name, latitude, longitude, codes in ("\n" .. STATIONS):gmatch("\n([^\n=]+)=([%d.]+),(-?[%d.]+) ([%d,]+)") do
		local place = { name = name, latitude = tonumber(latitude), longitude = tonumber(longitude), codes = {} }
		for code in codes:gmatch("%d+") do
			place.codes[#place.codes + 1] = code
			nameByCode[code] = name
		end
		places[#places + 1], placeByName[name], names[#names + 1] = place, place, name
	end
end

local function stationNames()
	readStations()
	return names
end

-- @param list les valeurs choisies, aucune pour toutes
local function isChosen(list, value)
	for _, each in ipairs(list) do
		if each == value then return true end
	end
	return #list == 0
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
	local function switch(isUseful, key, label, default)
		add(isUseful, { key = key, type = "boolean", label = label, default = default })
	end
	local function slider(isUseful, key, label, unit, min, max, step, default)
		add(isUseful, { key = key, type = "number", label = label, unit = unit, min = min, max = max, step = step, default = default })
	end
	local function choice(isUseful, key, label, options)
		add(isUseful, { key = key, type = "choice", label = label, options = options, default = options[1] })
	end
	local current = settings or {}
	local days = current.days or {}

	-- Quelle gare, et quand
	switch(true, "nearest", "Suivre la gare la plus proche", true)
	add(not current.nearest, {
		key = "station", type = "choice", label = "Gare", options = stationNames, default = "Paris Montparnasse"
	})
	choice(true, "where", "Quand l'afficher", { IN_STATION, NEARBY, ALWAYS })
	slider(current.where == IN_STATION, "radius", "Distance pour être en gare", "m", 100, 1500, 50, 400)
	slider(current.where == NEARBY, "distance", "Distance de la gare", "km", 1, 30, 1, 5)
	slider(current.where ~= ALWAYS, "stay", "Attendre sur place avant d'afficher", "min", 0, 10, 1, 0)
	switch(current.where ~= ALWAYS, "opens", "Ouvrir le tableau en arrivant", true)
	add(true, { key = "days", type = "choices", label = "Jours", options = DAYS, placeholder = "Tous les jours" })
	switch(true, "perDay", "Heures différentes selon le jour", false)
	add(not current.perDay, { key = "hours", type = "hours", label = "Heures", placeholder = "Toute la journée" })
	for index, day in ipairs(DAYS) do
		add(current.perDay and isChosen(days, day), {
			key = "hours" .. index, type = "hours", label = day, placeholder = "Toute la journée"
		})
	end

	-- Quels trains
	add(true, {
		key = "destinations", type = "choices", label = "Destinations (3 au maximum)",
		options = stationNames, placeholder = "Toutes"
	})
	add(true, { key = "kinds", type = "choices", label = "Types de trains", options = KINDS, placeholder = "Tous" })
	slider(true, "minutes", "Trains des prochaines", "min", 10, 180, 10, 180)
	switch(true, "cancelled", "Montrer les trains supprimés", true)
	switch(true, "arrivals", "Montrer aussi les arrivées", true)
	switch(true, "empty", "Rester affiché sans aucun train", false)

	-- Le tableau
	choice(true, "colors", "Couleurs", { "Tableau de gare", "Île" })
	switch(true, "frame", "Bord autour du tableau", false)
	switch(true, "animations", "Animations", true)
	slider(true, "rows", "Trains visibles sans défiler", "", 2, 7, 1, 5)
	slider(true, "most", "Trains au maximum", "", 5, 40, 5, 20)
	switch(true, "showKind", "Type de train", true)
	switch(true, "showNumber", "Numéro du train", true)
	switch(true, "showPlatform", "Voie", true)
	switch(true, "showState", "À l'heure, en retard ou supprimé", true)
	switch(#(current.destinations or {}) > 0, "showArrival", "Heure d'arrivée à la destination", true)
	choice(true, "stops", "Arrêts desservis", { ON_TOUCH, "Toujours", NEVER })
	slider(current.stops ~= NEVER, "stopCount", "Arrêts dans le détail", "", 3, 10, 1, 7)

	-- L'île fermée, et le reste
	choice(true, "closedIdle", "Île fermée sans train suivi", { "État du trafic", "Nombre de départs", "Icône seule" })
	choice(true, "closedStart", "Île fermée avec un train suivi", { "Voie", "Type de train" })
	choice(true, "closedEnd", "Départ dans l'île fermée", { "Attente", "Heure de départ" })
	switch(true, "platformAlert", "Ouvrir quand la voie du train suivi est connue", true)
	slider(true, "pause", "Durée du bouton masquer", "min", 10, 120, 10, 30)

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

local station -- la gare montrée, nil s'il n'y en a pas
local distance -- jusqu'à elle, en mètres, nil sans position
local nearby, nearbySince -- la gare où l'on vient d'arriver
local locatedAt, nextLocate = 0, 0
local usedReach
local lastPosition, lastNearest
local requests -- les codes à demander, en plusieurs fois s'il y en a trop
local destinations -- celles qui comptent, par code
local departures, arrivals -- les trains, nil sans réponse
local nextAsk, shownFrom, expiresAt
local stops, stopsAt = {}, 0 -- les arrêts, par numéro de train
local lastAsk = 0
local usedSettings
local hiddenUntil = 0
local alert, visits, isPresent = nil, 0, false -- ce qui ouvre l'île, une fois par arrivée
local view -- ce que l'utilisateur regarde : arrivées ou départs, la liste entière ou son début, et le train ouvert
local followed, followedPlatform -- le numéro du train suivi, et sa voie
local isOpen = false

local function resetView() view = { isWhole = false, isArrivals = false, open = nil } end

local function useStation(place)
	station, requests, destinations = place, {}, {}
	departures, arrivals, expiresAt = nil, nil, 0
	stops, stopsAt = {}, 0
	alert, isPresent, followed, followedPlatform = nil, false, nil, nil
	resetView()
	-- Une nouvelle gare attend son tour comme les autres.
	nextAsk = lastAsk + PAUSE
	if not station then return end

	local count, codes = 0, {}
	for _, name in ipairs(settings.destinations) do
		local other = placeByName[name]
		-- Arrivé à une destination, seules les autres comptent : le même réglage sert à l'aller et au retour.
		if other and other ~= station and count < MAX_DESTINATIONS then
			count = count + 1
			for _, code in ipairs(other.codes) do
				destinations[code] = name
				codes[#codes + 1] = code
			end
		end
	end

	-- Les trains de la gare, avec les arrivées aux destinations. Les grandes gares ont plusieurs codes.
	local request = { table.unpack(station.codes) }
	requests[1] = request
	for _, code in ipairs(codes) do
		if #request == MAX_CODES then
			request = {}
			requests[#requests + 1] = request
		end
		request[#request + 1] = code
	end
end

local function readSettings()
	local chosenReach = settings.radius .. "|" .. settings.distance
	if chosenReach ~= usedReach then usedReach, nextLocate = chosenReach, 0 end
	local key = tostring(settings.nearest) .. settings.station .. settings.where .. "|" .. table.concat(settings.destinations, "|")
	if key == usedSettings then return end
	usedSettings = key
	hiddenUntil, shownFrom, locatedAt, nextLocate = 0, os.time(), 0, 0
	lastPosition, nearby = nil, nil
	readStations()
	useStation(nil)
end

-- En mètres. La Terre est plate à cette échelle.
local function distanceTo(place, position)
	local north = place.latitude - position.latitude
	local east = (place.longitude - position.longitude) * math.cos(math.rad(position.latitude))
	return math.sqrt(north * north + east * east) * 111195
end

-- La distance où une gare compte, et une marge pour ne pas hésiter au bord
local function reach()
	if settings.where == IN_STATION then return settings.radius, 100 end
	if settings.where == NEARBY then return settings.distance * 1000, 200 end
	return math.huge, 200
end

-- @return la position si elle est assez précise, ou nil et pourquoi elle manque
local function readPosition()
	local position, reason = bridge.location()
	local vague = settings.where == IN_STATION and math.max(settings.radius, 200) or 2000
	if position and (position.accuracy or 0) > vague then return nil, "vague" end
	return position, reason
end

local function nearestTo(position)
	-- Il y a beaucoup de gares : elles ne sont comparées que si le téléphone a bougé.
	if lastPosition and distanceTo(lastPosition, position) < 20 then return lastNearest end
	lastPosition = { latitude = position.latitude, longitude = position.longitude }
	local best
	for _, place in ipairs(places) do
		local length = distanceTo(place, position)
		if not best or length < best then best, lastNearest = length, place end
	end
	return lastNearest
end

-- Loin de tout, la position n'est relue qu'après le temps qu'il faut au moins pour arriver.
local function pauseLocation(position, meters, now)
	nextLocate = math.min(position.time or now, now) + math.min(meters / SPEED, FAR_PAUSE)
end

-- Trouve la gare à montrer. @return pourquoi la position manque, ou nil
local function locate(now)
	local fixed = not settings.nearest and placeByName[settings.station] or nil
	if fixed and settings.where == ALWAYS then
		if station ~= fixed then useStation(fixed) end
		return nil
	end

	if not station and now < nextLocate then return end
	local position, reason = readPosition()
	if not position then
		if station and now > locatedAt + PATIENCE then useStation(nil) end
		return reason
	end

	locatedAt = now
	local limit, margin = reach()
	local closest = fixed or nearestTo(position)
	local length = distanceTo(closest, position)
	if station then
		distance = distanceTo(station, position)
		if distance <= limit + margin and distance <= length + margin then return end
	end
	if length > limit then
		nearby = nil
		pauseLocation(position, length - limit, now)
		if station then useStation(nil) end
		return
	end
	if nearby ~= closest then nearby, nearbySince = closest, now end
	-- Dans un train qui passe, la gare ne compte pas.
	if settings.where ~= ALWAYS and now < nearbySince + settings.stay * 60 then
		if station then useStation(nil) end
		return
	end
	distance = length
	useStation(closest)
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

-- @return une fonction qui lit un texte de cet objet, et une qui y lit un nombre
local function reader(object)
	return function(name) return object:match('"' .. name .. '":"([^"]*)"') end,
		function(name) return tonumber(object:match('"' .. name .. '":(-?%d+)')) end
end

-- Les heures sont en secondes depuis minuit. @return une fonction qui donne minuit d'un jour, nil pour celui du fichier
local function midnightsOf(body)
	local zone = (body:match('"collecte_le":"([^"]+)"') or ""):match("[+-]%d+:%d+$") or "+01:00"
	local today = body:match('"jour":"([^"]+)"')
	return function(day) return seconds((day or today or "") .. "T00:00:00" .. zone) end
end

-- @return le nom d'une catégorie de trains
local function kindOf(category, number)
	if category:find("Coach") then return "Car" end
	if category == "highSpeedRail" then return "TGV" end
	if category == "suburbanRailway" then return "Banlieue" end
	if category == "tramTrain" then return "Tram-train" end
	if category == "longDistance" or category == "interregionalRail" and #number <= 4 then return "Grande ligne" end
	if category == "regionalRail" or category == "interregionalRail" or category == "local" then return "TER" end
	return "Train"
end

-- Dans l'ordre, et deux trains accrochés n'en font qu'un.
local function sorted(trains)
	local found, known = {}, {}
	for _, train in ipairs(trains) do
		local key = train.planned .. train.place .. (train.platform or "")
		if not known[key] then found[#found + 1] = train end
		known[key] = true
	end
	table.sort(found, function(a, b)
		if a.time ~= b.time then return a.time < b.time end
		return a.number < b.number
	end)
	return found
end

-- La réponse contient deux listes d'objets simples : les passages dans les gares demandées, et les noms des gares.
-- @param bodies une réponse par demande, la première avec les trains de la gare
-- @return les départs, les arrivées, et jusqu'à quand ils comptent
local function readTrains(bodies)
	local body = bodies[1]
	local midnight = midnightsOf(body)
	if not midnight() then return nil end

	local function nameOf(code)
		return nameByCode[code] or (body:match('"' .. code .. '":"([^"]+)"') or "Gare inconnue"):gsub(" %- Hall.*", "")
	end
	local isHere = {}
	for _, code in ipairs(station.codes) do isHere[code] = true end

	local leaving, coming, there = {}, {}, {}
	local passages = ""
	for _, each in ipairs(bodies) do passages = passages .. (each:match('"passages":(%b[])') or "") end
	for object in passages:gmatch("%b{}") do
		local word, number = reader(object)
		local start = midnight(word("j")) or midnight()
		local code, train = word("s"), word("n") or ""
		local isCancelled = number("an") == 1 or number("x") == 1
		local function passage(planned, late, place)
			return {
				number = train, kind = kindOf(word("pr") or "", train), platform = word("v"), place = place, name = nameOf(place),
				planned = start + planned, late = late or 0, time = start + planned + (late or 0),
				isCancelled = isCancelled, isLive = number("nm") ~= 1
			}
		end
		local departure, arrival = number("d"), number("a")
		if isHere[code] and number("p") ~= 1 then
			if departure then leaving[#leaving + 1] = passage(departure, number("rd"), word("de") or "") end
			if arrival then coming[#coming + 1] = passage(arrival, number("ra"), word("o") or "") end
		elseif destinations[code] and arrival then
			there[train] = there[train] or {}
			local stop = passage(arrival, number("ra"), code)
			stop.name = destinations[code]
			table.insert(there[train], stop)
		end
	end

	local wanted = {}
	for _, train in ipairs(leaving) do
		-- Où il s'arrête parmi les destinations. Un train supprimé y est supprimé aussi.
		for _, stop in ipairs(there[train.number] or {}) do
			local isServed = train.isCancelled or not stop.isCancelled
			if stop.planned > train.planned and isServed and (not train.arrival or stop.time < train.arrival.time) then
				train.arrival = stop
			end
		end
		-- Une arrivée dans plus de 3 heures n'est pas donnée, mais le terminus est connu.
		if next(destinations) == nil or train.arrival or destinations[train.place] then wanted[#wanted + 1] = train end
	end
	return sorted(wanted), sorted(coming), seconds(body:match('"perime_apres":"([^"]+)"') or "")
end

-- @return la page, ou nil
local function get(url)
	local answer = bridge.http{ url = url }
	if answer and answer.status == 200 then return answer.body end
	print("Pas de réponse", answer and answer.status or "")
end

local function ask()
	lastAsk = os.time()
	local bodies = {}
	for index, codes in ipairs(requests) do
		bodies[index] = get(URL .. table.concat(codes, ",") .. ".json")
		if not bodies[index] then return end
	end
	local leaving, coming, expiry = readTrains(bodies)
	if not leaving then return print("Réponse inattendue") end
	departures, arrivals, expiresAt = leaving, coming, expiry or lastAsk + 15 * 60
end

-- Lit les arrêts des trains du tableau en une fois : le service n'a pas d'adresse pour un seul train.
local function readStops()
	stopsAt = os.time()
	local body = get(ALL_TRAINS)
	if not body then return end
	local midnight = midnightsOf(body)
	local found = {}
	local function add(train)
		local _, last = body:find('"' .. train.number .. '":{', 1, true)
		local object = last and not found[train.number] and body:match("^%b{}", last)
		if not object then return end
		local start = midnight(object:match('"j":"([^"]+)"')) or 0
		local list = {}
		for each in (object:match('"ar":(%b[])') or ""):gmatch("%b{}") do
			local word, number = reader(each)
			local code, arrival, departure = word("s") or "", number("a"), number("d")
			local time = arrival or departure
			if time then
				-- Quelques gares, comme celles de la RATP, n'ont pas de nom ici.
				list[#list + 1] = {
					code = code, name = nameByCode[code], platform = word("v"), isCancelled = number("x") == 1,
					time = start + time + (number(arrival and "ra" or "rd") or 0)
				}
			end
		end
		found[train.number] = list
	end
	for _, train in ipairs(departures or {}) do add(train) end
	for _, train in ipairs(arrivals or {}) do add(train) end
	stops = found
end

-- @return les arrêts qui suivent la gare, ou ceux d'avant pour une arrivée, ou nil s'ils ne sont pas connus
local function stopsOf(train, isArrival)
	local list = stops[train.number]
	if not list then return nil end
	local before, after, isPassed = {}, {}, false
	for _, stop in ipairs(list) do
		if isChosen(station.codes, stop.code) then
			isPassed = true
		elseif stop.name then
			local side = isPassed and after or before
			side[#side + 1] = stop
		end
	end
	return isArrival and before or after
end

-- Les trains à venir, le plus proche en premier. @return nil sans données récentes
local function nextTrains(list, now)
	-- Des retards trop anciens tromperaient.
	if not list or now > expiresAt then return nil end
	local found = {}
	for _, train in ipairs(list) do
		local isWanted = isChosen(settings.kinds, train.kind) and (settings.cancelled or not train.isCancelled)
		if isWanted and train.time > now - 30 and train.time <= now + settings.minutes * 60 then found[#found + 1] = train end
	end
	return found
end

-- @param day 1 pour lundi. @return ses heures, vides pour toute la journée, ou nil si ce jour n'est pas choisi
local function hoursOf(day)
	if not isChosen(settings.days, DAYS[day]) then return nil end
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

local function text(value, size, color, isBold)
	return { type = "text", text = value, textSize = size, color = color or "white", bold = isBold or false }
end

local function row(gap, children) return { type = "row", gap = gap, children = children } end

local function column(gap, align, children) return { type = "column", gap = gap, align = align, children = children } end

local function box(child, options)
	options.type, options.children = "box", { child }
	return options
end

-- Les animations, que les réglages peuvent couper. Une application trop ancienne les ignore.
local function moving(node, motion)
	if not settings.animations then return node end
	for key, value in pairs(motion) do node[key] = value end
	return node
end

local function clock(time) return os.date("%H:%M", time) end

local function minutesTo(time, now) return math.max(0, math.floor((time - now) / 60)) end

local function wait(train, now)
	if train.isCancelled then return "Supprimé" end
	local minutes = minutesTo(train.time, now)
	if minutes >= 60 then return string.format("%d h %02d", math.floor(minutes / 60), minutes % 60) end
	return minutes == 0 and "Départ" or minutes .. " min"
end

-- @return l'état d'un train, et sa couleur
local function stateOf(train, colors)
	if train.isCancelled then return "Supprimé", colors.cancelled end
	local minutes = math.floor(train.late / 60)
	if minutes > 0 then return "Retard " .. minutes .. " min", colors.late end
	return train.isLive and "À l'heure" or "Horaire prévu", colors.details
end

-- Les coins ronds de l'île ne laissent pas la place à moins.
local MARGIN = 18
-- La hauteur d'un train du tableau, et ce qui dépasse du suivant pour montrer que la liste continue
local TRAIN_HEIGHT, PEEK = 65, 30

-- Ce qu'il faut pour dessiner un tableau : la gare, les trains, ce qui est regardé, et ce que font les boutons.
-- Les exemples des réglages n'ont pas de boutons.

local function platformBox(platform, size, colors)
	-- Comme en gare, la case reste vide tant que la voie n'est pas connue.
	local name = platform and text(platform, #platform > 2 and 12 or 16, colors.text, true) or text("", 12)
	return box(moving(name, { animate = "slide" }), {
		width = size, height = 32, corner = 6, border = platform and 2 or 1, borderColor = platform and colors.text or colors.details
	})
end

local function stopRow(stop, colors)
	local name = text(stop.name, 13, stop.isCancelled and colors.cancelled or colors.text)
	name.flex = true
	return row(10, {
		box(text(clock(stop.time), 13, colors.time, true), { width = 44, align = "start" }), name,
		stop.isCancelled and text("Non desservi", 12, colors.cancelled)
			or stop.platform and settings.showPlatform and text("Voie " .. stop.platform, 12, colors.details) or nil
	})
end

-- Un train suivi puis supprimé peut encore être oublié.
local function canFollow(board, train)
	return not board.isArrivals and (not train.isCancelled or board.followed == train.number)
end

-- Ce qui s'ouvre sous un train
local function detailsOf(board, train)
	local colors, lines = board.colors, {}
	local function say(words, color) lines[#lines + 1] = text(words, 13, color or colors.text) end

	if not train.isCancelled then
		local verb = board.isArrivals and "Arrivée " or "Départ "
		local due = train.late >= 60 and verb .. "vers " .. clock(train.time) .. " au lieu de " .. clock(train.planned)
			or verb .. "à " .. clock(train.time)
		local minutes = minutesTo(train.time, board.now)
		say(due .. (minutes > 0 and minutes < 60 and ", dans " .. minutes .. " min" or ""))
	end

	if settings.stops ~= NEVER then
		local list = board.stopsOf(train)
		if not list then
			say(board.isLoading and "Lecture des arrêts…" or "Arrêts indisponibles", colors.details)
		elseif #list > 0 then
			local max = math.floor(settings.stopCount)
			for index, stop in ipairs(list) do
				-- Les premiers, puis le dernier.
				if index < max or index == #list then lines[#lines + 1] = stopRow(stop, colors) end
				if index == max and #list > max then
					local others = #list - max
					say(others == 1 and "… 1 autre arrêt" or "… " .. others .. " autres arrêts", colors.details)
				end
			end
		end
	end

	if not canFollow(board, train) then return lines end
	local isFollowed = board.followed == train.number
	if island.api then
		say(isFollowed and "Appui long pour ne plus suivre ce train" or "Appui long pour suivre ce train", colors.details)
		return lines
	end
	-- Une application trop ancienne ne connaît pas l'appui long.
	lines[#lines + 1] = box(text(isFollowed and "Ne plus suivre" or "Suivre ce train", 13, colors.onButton, true), {
		corner = 16, paddingX = 14, paddingY = 7, background = colors.button,
		onClick = board.on and function() board.on.follow(train) end or nil
	})
	return lines
end

local function trainRow(board, train, index)
	local colors = board.colors
	local state, stateColor = stateOf(train, colors)

	local facts = {}
	local what = (settings.showKind and train.kind or "") .. (settings.showNumber and " " .. train.number or "")
	if what ~= "" then facts[1] = text((what:gsub("^ ", "")), 12, colors.details) end
	if settings.showState then facts[#facts + 1] = moving(text(state, 12, stateColor, stateColor ~= colors.details), { animate = true }) end

	local lines = { text(train.name, 16, train.isCancelled and colors.details or colors.text, true) }
	if #facts > 0 then lines[#lines + 1] = row(8, facts) end
	if settings.showArrival and train.arrival and not train.isCancelled then
		lines[#lines + 1] = text(train.arrival.name .. " à " .. clock(train.arrival.time), 12, colors.text)
	end
	local isOpened = board.open == train.number
	if settings.stops == "Toujours" and not isOpened then
		local served = {}
		for _, stop in ipairs(board.stopsOf(train) or {}) do
			if not stop.isCancelled then served[#served + 1] = stop.name end
		end
		if #served > 0 then
			local via = text(table.concat(served, " · "), 11, colors.details)
			via.lines = 2
			lines[#lines + 1] = via
		end
	end
	local words = column(1, "start", lines)
	words.flex = true

	local platform = not train.isCancelled and train.platform or nil
	local time = text(clock(train.planned), 17, train.isCancelled and colors.details or colors.time, true)
	local cells = { box(time, { width = 50, align = "start" }), words }
	if board.followed == train.number then
		local pin = { type = "icon", icon = "push_pin", size = 16, color = colors.time, id = "pin " .. train.number }
		cells[#cells + 1] = moving(pin, { enter = "scale" })
	end
	if settings.showPlatform then
		local place = platformBox(platform, 38, colors)
		-- Elle vient de l'île fermée, qui montre la voie du train suivi.
		if board.followed == train.number and settings.animations then place.id = "platform" end
		cells[#cells + 1] = place
	end
	local line = row(10, cells)
	line.paddingX, line.paddingY = MARGIN, 8

	local content = { line }
	if isOpened then
		local details = column(6, "start", detailsOf(board, train))
		details.flex = true
		local below = row(0, { details })
		below.paddingX, below.paddingY = MARGIN, 2
		local opened = column(0, "start", { below, { type = "spacer", height = 8 } })
		opened.id = "details " .. train.number
		content[2] = moving(opened, { enter = "expand" })
	end
	local whole = column(0, "start", content)
	-- Un train qui passe est dans les deux tableaux, où ce n'est pas la même ligne.
	whole.id = (board.isArrivals and "arrival " or "departure ") .. train.number
	-- Le détail se referme aussi en le touchant.
	whole.onClick = board.on and function() board.on.open(train) end or nil
	whole.onLongClick = board.on and canFollow(board, train) and function() board.on.follow(train) end or nil
	-- Un train ouvert reste entier à l'écran.
	whole.focus = isOpened
	moving(whole, { enter = "expand" })
	whole.background = board.shades.rows[(index - 1) % 2 + 1] or index % 2 == 1 and "card" or nil
	return whole
end

local function messageRow(board, message)
	local words = text(message, 15, board.colors.text)
	words.lines, words.flex = 4, true
	local line = row(0, { words })
	line.paddingX, line.paddingY, line.background = MARGIN, 14, board.shades.rows[1]
	return line
end

local function iconButton(icon, color, onClick)
	return box({ type = "icon", icon = icon, size = 20, color = color }, { size = 34, corner = 17, onClick = onClick })
end

-- "Départs" et "Arrivées", à toucher pour passer de l'un à l'autre
local function titles(board)
	local colors = board.colors
	if not settings.arrivals then return text("Départs", 19, colors.text, true) end
	local function tab(name, isShown, isArrivals)
		return box(text(name, 15, isShown and colors.onButton or colors.text, true), {
			-- Le fond glisse d'un titre à l'autre.
			id = isShown and settings.animations and "tab" or nil,
			corner = 14, paddingX = 10, paddingY = 4, background = isShown and colors.button or nil,
			onClick = board.on and not isShown and function() board.on.view(isArrivals) end or nil
		})
	end
	return row(2, { tab("Départs", not board.isArrivals, false), tab("Arrivées", board.isArrivals, true) })
end

-- Le tableau ouvert. @param message à la place des trains
local function boardOf(board, message)
	local colors = board.colors
	local place = text(board.place, 13, colors.details, true)
	local left = column(4, "start", { titles(board), place })
	left.flex = true
	local header = row(8, {
		left, text(clock(board.now), 20, colors.time, true),
		iconButton("close", colors.text, board.on and board.on.hide or nil)
	})
	header.paddingX, header.paddingY, header.background = MARGIN, 14, board.shades.header
	if settings.animations then header.id = "header" end

	local content = { header }
	if message then content[2] = messageRow(board, message) end
	local list = {}
	-- Une application trop ancienne ne fait pas défiler : la suite s'ouvre en la touchant.
	local isCut = not island.api and not board.isWhole and #board.trains > settings.rows
	for index = 1, message and 0 or math.min(#board.trains, isCut and settings.rows or settings.most) do
		list[index] = trainRow(board, board.trains[index], index)
	end
	if #list > 0 then
		local trains = column(0, "start", list)
		trains.id = board.isArrivals and "arrivals" or "departures"
		if #list > settings.rows then trains.scroll = math.floor(settings.rows) * TRAIN_HEIGHT + PEEK end
		content[#content + 1] = trains
	end
	if isCut then
		local more = box(text("Voir les trains suivants", 13, colors.text, true), { flex = true })
		local footer = row(0, { more })
		footer.paddingX, footer.paddingY, footer.background = MARGIN, 10, board.shades.header
		footer.onClick = board.on and board.on.showAll or nil
		content[#content + 1] = footer
	end
	local whole = column(0, "start", content)
	-- L'île arrondit elle-même ce qui va jusqu'à son bord.
	whole.corner = island.api and not settings.frame and 0 or 24
	-- Sans fond, les coins ne seraient pas arrondis.
	whole.background = board.shades.header or nil
	return whole
end

-- @return ce qu'il faut savoir des prochains départs quand aucun n'est suivi, et sa couleur
local function traffic(trains)
	local late, cancelled, isLive = 0, 0, false
	for _, train in ipairs(trains) do
		if train.isCancelled then cancelled = cancelled + 1 elseif train.late >= 60 then late = late + 1 end
		isLive = isLive or train.isLive
	end
	if late > 0 and cancelled > 0 then return late + cancelled .. " perturbés", "red" end
	if cancelled > 0 then return cancelled .. (cancelled > 1 and " supprimés" or " supprimé"), "red" end
	if late > 0 then return late .. (late > 1 and " retards" or " retard"), "yellow" end
	if isLive then return "À l'heure" end
	return #trains .. (#trains > 1 and " trains" or " train")
end

-- L'île fermée, sans voie ni attente tant qu'aucun train n'est suivi : ce ne serait celles de personne.
-- @param first le train suivi ou le prochain, nil s'il n'y en a pas
local function closed(board, first)
	local shade = board.shades.rows[1]
	local color = shade and "#FFFFFF" or "white"
	local isFollowed = first and first.number == board.followed
	local start = { type = "icon", icon = "train", size = 16, color = color }
	if isFollowed then
		local platform = settings.closedStart == "Voie" and not first.isCancelled and first.platform
		start = moving(text(platform and "Voie " .. platform or first.kind, 13, color, true), { animate = "slide" })
	end
	local badge = box(start, {
		id = isFollowed and settings.animations and "platform" or nil,
		height = 24, corner = 12, paddingX = isFollowed and 8 or 4, background = shade or "card"
	})

	local words, wordsColor
	local leaving = board.leaving
	if isFollowed then
		words = settings.closedEnd == "Attente" and wait(first, board.now) or first.isCancelled and "Supprimé" or clock(first.time)
	elseif settings.closedIdle == "Icône seule" then
		words = nil
	elseif not leaving then
		words = "–"
	elseif #leaving == 0 then
		words = "Aucun train"
	elseif settings.closedIdle == "Nombre de départs" then
		words = #leaving .. (#leaving > 1 and " trains" or " train")
	else
		words, wordsColor = traffic(leaving)
	end
	-- Le train suivi va partir : cela mérite un regard.
	local isLeaving = isFollowed and not first.isCancelled and minutesTo(first.time, board.now) < 2
	local time = words and moving(text(words, 14, wordsColor, true), { animate = "slide", loop = isLeaving and "blink" or nil })
	-- Le début de l'île fermée n'a pas de marge.
	return box(badge, { paddingX = 4 }), time
end

-- @param first le train de l'île fermée, nil s'il n'y en a pas
local function screen(board, first, message)
	local start, time = closed(board, first)
	return {
		compactStart = start, compactEnd = time, expanded = boardOf(board, message), margin = settings.frame and 16 or 0,
		view = board.isArrivals and "arrivals" or "departures",
		viewAnimation = not settings.animations and "none" or board.isArrivals and "slide left" or "slide right"
	}
end

local function newBoard(place, now, trains, isArrivals)
	local colors = settings.colors == "Île" and ISLAND or BOARD
	return {
		place = place, now = now, trains = trains, isArrivals = isArrivals, leaving = trains, colors = colors,
		shades = isArrivals and colors.arrivals or colors.departures, stopsOf = function() return nil end
	}
end

local function noTrain(isArrivals)
	return (isArrivals and "Aucune arrivée" or "Aucun départ") .. " dans les " .. math.floor(settings.minutes) .. " prochaines minutes"
end

-- Le premier train qui part vraiment, ou celui qui est suivi
local function mainTrain(trains)
	local first = trains[1]
	for index = #trains, 1, -1 do
		if not trains[index].isCancelled then first = trains[index] end
	end
	for _, train in ipairs(trains) do
		if train.number == followed then first = train end
	end
	return first
end

local NO_POSITION = {
	permission = "Autorisez Dynamic Island à lire votre position, ou choisissez une gare fixe et « Toujours » dans les réglages",
	off = "Activez la localisation du téléphone, ou choisissez une gare fixe et « Toujours » dans les réglages",
	vague = "Votre position est trop imprécise : autorisez la position exacte, ou choisissez une gare fixe et « Toujours »",
	unknown = "Votre position est introuvable pour l'instant"
}

local function hide()
	-- Ce qui a déjà ouvert l'île ne l'ouvre pas une autre fois.
	alert = nil
	island.hide()
end

local render
local isLoading = false

local function areStopsOld() return os.time() >= stopsAt + STOPS_AGE end

local function loadStops()
	if settings.stops == NEVER or not areStopsOld() then return end
	isLoading = true
	render()
	readStops()
	isLoading = false
	render()
end

-- Ce que font les boutons
local actions = {
	open = function(train)
		view.open = view.open ~= train.number and train.number or nil
		render()
		if view.open then loadStops() end
	end,
	follow = function(train)
		local isNew = followed ~= train.number
		followed, followedPlatform = isNew and train.number or nil, isNew and train.platform or nil
		bridge.toast(isNew and "L'île fermée suit ce train" or "L'île fermée montre le prochain train")
		render()
	end,
	view = function(isArrivals)
		view = { isWhole = false, isArrivals = isArrivals, open = nil }
		render()
	end,
	showAll = function()
		view.isWhole = true
		render()
	end,
	hide = function()
		hiddenUntil = os.time() + settings.pause * 60
		bridge.toast("Trains masqués pendant " .. math.floor(settings.pause) .. " minutes")
		hide()
	end
}

-- Suit la voie du train choisi, et l'oublie quand il est parti
local function checkFollowed(trains)
	if not followed or not trains then return end
	for _, train in ipairs(trains) do
		if train.number == followed then
			if train.platform and train.platform ~= followedPlatform and settings.platformAlert then
				alert = "voie " .. train.number .. " " .. train.platform
				resetView()
			end
			followedPlatform = train.platform
			return
		end
	end
	followed, followedPlatform = nil, nil
end

render = function()
	local now = os.time()
	if not station or now < hiddenUntil then return hide() end
	local leaving, coming = nextTrains(departures, now), nextTrains(arrivals, now)
	checkFollowed(leaving)

	if not isPresent and leaving then
		isPresent, visits = true, visits + 1
		if settings.opens and settings.where ~= ALWAYS then alert = "gare " .. visits end
	end

	local isArrivals = view.isArrivals and settings.arrivals
	local board = newBoard(station.name, now, (isArrivals and coming or leaving) or {}, isArrivals)
	board.on, board.isWhole, board.open, board.followed = actions, view.isWhole, view.open, followed
	board.leaving = leaving
	board.isLoading = isLoading
	board.stopsOf = function(train) return stopsOf(train, isArrivals) end

	local message
	if not leaving then
		message = "Les trains en direct sont indisponibles"
	elseif #board.trains == 0 then
		message = noTrain(isArrivals)
	end
	-- Sans départ, seulement au début, pour montrer que le script fonctionne, ou quand on regarde le tableau.
	local isUseful = leaving and #leaving > 0 or settings.empty or now < shownFrom + 90 and lastAsk >= shownFrom or isOpen and leaving
	if not isUseful then return hide() end

	local content = screen(board, leaving and mainTrain(leaving), message)
	content.autoExpand, content.alertId = alert ~= nil, alert
	island.show(content)
end

function onExpanded()
	isOpen = true
	if station and settings.stops == "Toujours" then loadStops() end
end

function onCollapsed()
	isOpen = false
	if not view then return end
	resetView()
	render()
end

-- Un tableau d'exemple, vers les destinations choisies s'il y en a.
-- @param examples le type, l'attente et le retard en minutes, la voie, et s'il est supprimé
local function demo(examples, isArrivals, open)
	local place = station and station.name or not settings.nearest and settings.station or "Lyon Part Dieu"
	local targets, now = {}, os.time()
	local function add(name)
		if name ~= place then targets[#targets + 1] = name end
	end
	for _, name in ipairs(isArrivals and {} or settings.destinations) do add(name) end
	local hasChoice = #targets > 0
	if not hasChoice then
		for _, name in ipairs({ "Grenoble", "Paris Gare de Lyon", "Dijon", "Marseille Saint-Charles", "Chambéry" }) do add(name) end
	end
	local all = {}
	for index, example in ipairs(examples) do
		local kind, minutes, late, platform, isCancelled = table.unpack(example, 1, 5)
		local name, time = targets[(index - 1) % #targets + 1], now + minutes * 60
		all[index] = {
			number = tostring((kind == "TGV" and 6600 or 17600) + index * 7), kind = kind, place = "", name = name, platform = platform,
			time = time, planned = time - late * 60, late = late * 60, isCancelled = isCancelled, isLive = true,
			arrival = hasChoice and { name = name, time = time + 75 * 60 } or nil
		}
	end
	local board = newBoard(place, now, all, isArrivals)
	board.open = open and all[open] and all[open].number
	board.followed = board.open
	board.stopsOf = function(train)
		return {
			{ name = "Bourgoin-Jallieu", time = train.time + 24 * 60, platform = "2" }, { name = "Voiron", time = train.time + 58 * 60 },
			{ name = train.name, time = train.time + 75 * 60, platform = "4" }
		}
	end
	return screen(board, mainTrain(all), #all == 0 and noTrain(isArrivals) or nil)
end

-- Les exemples montrés dans les réglages. Leurs noms décident de leur ordre.
function getTestActivities()
	local shown = {
		["1. Départs"] = demo({
			{ "TER", 4, 0, "B" }, { "TGV", 12, 10, "K" }, { "TER", 21, 0, "1B" }, { "TER", 34, 0, nil, true }, { "TGV", 48, 0 }
		}),
		["2. Détail d'un train"] = demo({ { "TER", 9, 0, "B" }, { "TGV", 25, 5, "K" }, { "TER", 42, 0 } }, false, 1),
		["4. Aucun départ"] = demo({})
	}
	if settings.arrivals then
		shown["3. Arrivées"] = demo({ { "TGV", 3, 0, "E" }, { "TER", 14, 6, "2" }, { "TER", 29, 0 } }, true)
	end
	if settings.nearest or settings.where ~= ALWAYS then
		local board = newBoard("Gare la plus proche", os.time(), {}, false)
		board.leaving = nil
		shown["5. Sans position"] = screen(board, nil, NO_POSITION.permission)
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
	if now < hiddenUntil then return hide() end
	if not isShownNow() then
		isPresent = false
		return hide()
	end

	local missing = locate(now)
	if not station then
		-- Au début seulement. Une position peut prendre un moment, sauf quand elle n'est pas permise.
		local isCertain = missing == "permission" or missing == "off" or now >= shownFrom + 40
		if missing and isCertain and now < shownFrom + 90 then
			local name = settings.nearest and "Gare la plus proche" or settings.station
			return island.show(screen(newBoard(name, now, {}, false), nil, NO_POSITION[missing]))
		end
		return hide()
	end

	if canAsk(now) then
		ask()
		now = os.time()
		-- Moins souvent tant qu'aucun train n'approche.
		local next = nextTrains(departures, now)
		nextAsk = now + (next and #next == 0 and 2 * PAUSE or PAUSE)
	end
	render()
	-- Les arrêts ne sont relus que devant quelqu'un.
	if isOpen and (view.open or settings.stops == "Toujours") then loadStops() end
end)

-- Produit par tools/lua/sncf_stations.py : nom=latitude,longitude code,...
STATIONS = [[
Abancourt=49.6852,1.7743 87313759
Abbaretz=47.5546,-1.5244 87481614
Abbeville=50.1022,1.8245 87317362
Ablon-sur-Seine=48.7255,2.4192 87545269
Achiet-le-Grand=50.1318,2.7802 87342048
Achères Grand Cormier=48.9552,2.0919 87386052
Achères Ville=48.9701,2.0774 87381657
Agay=43.4314,6.8565 87757559
Agde=43.3173,3.4662 87781278
Agen=44.2083,0.6209 87586008
Agonac=45.2866,0.7487 87595157
Aguilcourt - Variscourt=49.4080,3.9731 87171702
Aigrefeuille le Thou=46.0940,-0.9517 87485193
Aiguebelette-le-Lac=45.5363,5.8131 87741421
Aiguebelle=45.5437,6.3067 87741256
Aigueperse=46.0148,3.1983 87734129
Aigues-Mortes=43.5709,4.1912 87775858
Aiguillon=44.2987,0.3352 87586693
Aillevillers=47.9139,6.3373 87185629
Ailly-sur-Noye=49.7545,2.3642 87313221
Ailly-sur-Somme=49.9284,2.2006 87313098
Aimargues=43.6786,4.2083 87775833
Aime - La Plagne=45.5544,6.6486 87741769
Aiserey=47.1705,5.1582 87713636
Aix-en-Provence=43.5229,5.4453 87751404
Aix-en-Provence TGV=43.4552,5.3175 87319012
Aix-les-Bains le Revard=45.6882,5.9094 87741132
Aixe-sur-Vienne=45.7965,1.1457 87592667
Alaï=45.7521,4.7718 87722744
Albens=45.7859,5.9483 87746115
Albert=50.0055,2.6445 87313072
Albertville=45.6730,6.3832 87741645
Albi=43.9224,2.1380 87615005
Albi Madeleine=43.9380,2.1410 87615195
Albias=44.0919,1.4448 87613398
Albigny - Neuville=45.8749,4.8329 87721266
Alençon=48.4339,0.0985 87444711
Allassac=45.2589,1.4731 87594234
Allenc=44.5413,3.6639 87783654
Alleyras=44.9192,3.6735 87731885
Allée Royale=48.8143,2.0783 87710913
Allée de la Tour Rendez-Vous=48.8971,2.5065 87113878
Altkirch=47.6270,7.2392 87182238
Alès=44.1278,4.0849 87775288
Amagne - Lucquy=49.5238,4.4739 87172262
Ambazac=45.9529,1.4065 87592311
Amboise=47.4215,0.9813 87574343
Ambronay - Priay=46.0116,5.3383 87743146
Ambérieu-en-Bugey=45.9540,5.3424 87743716
Amiens=49.8907,2.3126 87313874
Amifontaine=49.4847,3.9106 87171744
Amilly Ouerray=48.4382,1.3893 87394205
Amplepuis=45.9710,4.3268 87721035
Ancenis=47.3693,-1.1778 87481192
Anchamps=49.9307,4.6702 87172858
Anché - Voulon=46.3496,0.2503 87575332
Ancy-sur-Moselle=49.0575,6.0628 87192419
Andelot-en-Montagne=46.8595,5.9236 87715102
Andorre – l’Hospitalet=42.5895,1.8003 87611517
Andrésy=48.9747,2.0493 87381491
Andrézieux-Bouthéon=45.5217,4.2548 87726406
Angers Maître École=47.4671,-0.5319 87484048
Angers Saint-Laud=47.4646,-0.5568 87484006
Angerville=48.3112,2.0035 87543090
Angoulins sur Mer=46.1081,-1.1155 87485102
Angoulême=45.6536,0.1646 87583005
Anizy - Pinon=49.4960,3.4488 87296566
Annappes=50.6228,3.1475 87286856
Annecy=45.9020,6.1218 87746008
Annemasse=46.1992,6.2365 87745497
Anor=49.9849,4.0930 87295055
Anse Halte=45.9393,4.7199 87721324
Anthéor Cap Roux=43.4350,6.8921 87757567
Antibes=43.5858,7.1195 87757674
Anvin=50.4468,2.2549 87317255
Apach=49.4588,6.3720 87191643
Appilly=49.5809,3.1222 87296459
Arbanats=44.6744,-0.3955 87582726
Arbois=46.9125,5.7648 87718155
Arc-et-Senans=47.0304,5.7768 87718841
Arcachon=44.6590,-1.1652 87582668
Arches=48.1198,6.5283 87144410
Arcy-sur-Cure=47.6008,3.7669 87683680
Arenc Euroméditerranée=43.3132,5.3676 87580340
Arengosse=44.0070,-0.8094 87671479
Argelès-sur-Mer=42.5440,3.0223 87784231
Argentan=48.7385,-0.0253 87444539
Argenteuil=48.9469,2.2573 87381848
Argentière=45.9819,6.9265 87746859
Argenton-sur-Creuse=46.5922,1.5183 87597120
Arles=43.6849,4.6320 87753657
Arleux=50.2863,3.1208 87345421
Armentières=50.6808,2.8776 87286146
Arnage=47.9286,0.1899 87396549
Arnèke=50.8315,2.4083 87281121
Arpajon=48.5862,2.2411 87545467
Arras=50.2867,2.7819 87342014
Arrou=48.0998,1.1286 87394486
Ars-sur-Moselle=49.0745,6.0776 87192401
Artenay=48.0809,1.8834 87543058
Artix=43.3931,-0.5702 87672212
Arvant=45.3654,3.3107 87734251
Ascq=50.6219,3.1599 87286864
Asnières-sur-Seine=48.9058,2.2832 87381137
Aspres-sur-Buëch=44.5194,5.7546 87763250
Assat=43.2544,-0.2950 87672162
Assier=44.6746,1.8698 87613075
Athis-Mons=48.7126,2.4037 87545251
Aubagne=43.2960,5.5666 87751750
Aubazines - Saint-Hilaire=45.1817,1.6412 87594465
Aubergenville Élisabethville=48.9718,1.8485 87386730
Aubiat=45.9838,3.1605 87734111
Aubie - Saint-Antoine=45.0151,-0.4199 87491233
Aubiet=43.6502,0.7891 87611764
Aubigny-au-Bac=50.2685,3.1587 87345447
Aubigny-en-Artois=50.3530,2.5928 87342246
Aubigné-Racan=47.6869,0.2658 87396572
Aubin=44.5273,2.2393 87613224
Aubin-Saint-Vaast=50.3946,1.9705 87316604
Auboué=49.2162,5.9715 87191684
Aubrives=50.1045,4.7617 87172122
Auch=43.6475,0.5967 87611749
Auchy-lès-Hesdin=50.3964,2.1022 87317230
Audrieu=49.2161,-0.5960 87444059
Audruicq=50.8757,2.0764 87281428
Audun-le-Roman=49.3668,5.8914 87194357
Auffay=49.7160,1.0984 87415158
Aulnat Aéroport=45.7921,3.1614 87562421
Aulnay-sous-Bois=48.9318,2.4943 87271411
Aulnoye-Aymeries=50.1975,3.8434 87295600
Aumale=49.7650,1.7560 87313767
Aumont-Aubrac=44.7182,3.2835 87783266
Auneau=48.4458,1.7800 87545657
Auray=47.6802,-3.0000 87476200
Aurec-sur-Loire=45.3712,4.1983 87726760
Aurillac=44.9211,2.4357 87645002
Auterive=43.3490,1.4688 87611384
Auvers-sur-Oise=49.0706,2.1753 87276543
Auxerre Saint-Gervais=47.7976,3.5851 87683573
Auxonne=47.1927,5.3774 87713347
Avallon=47.4958,3.9124 87683789
Avenay=49.0648,4.0437 87171579
Avenue Foch=48.8710,2.2756 87381038
Avenue Henri Martin=48.8644,2.2722 87381046
Avenue du Président Kennedy Maison de Radio France=48.8533,2.2800 87543207
Avesnelles=50.1186,3.9486 87295725
Avesnes-sur-Helpe=50.1267,3.9329 87295733
Avignon Centre=43.9419,4.8053 87765008
Avignon TGV=43.9216,4.7861 87318964,87981902
Avignonet-Lauragais=43.3639,1.7873 87616011
Avion=50.4072,2.8337 87342584
Avord=47.0349,2.6524 87576439
Avoudrey=47.1298,6.4346 87718551
Avranches=48.6902,-1.3701 87448514
Avrechy=49.4446,2.4180 87313296
Ax-les-Thermes=42.7248,1.8333 87611533
Ay=49.0487,4.0016 87171561
Aytré Plage=46.1274,-1.1280 87437806
Azay-le-Rideau=47.2663,0.4475 87571638
Azay-sur-Cher=47.3653,0.8600 87574442
Azerailles=48.4913,6.6958 87141408
Aéroport Charles de Gaulle 1=49.0096,2.5614 87271460
Aéroport Charles de Gaulle 2 TGV=49.0037,2.5709 87271494,87001479
Babinière=47.2588,-1.5449 87590349
Baccarat=48.4524,6.7438 87141416
Bagnac-sur-Célé=44.6652,2.1603 87613604
Bagneaux-sur-Loing=48.2305,2.7033 87684191
Bagnols - Chadenet=44.5286,3.6282 87783647
Bagnols-sur-Cèze=44.1616,4.6270 87764571
Baillargues=43.6533,4.0072 87773457
Bailleau-le-Pin=48.3668,1.3249 87394411
Bailleul=50.7292,2.7344 87286179
Bailleul-Sir-Berthoult=50.3351,2.8410 87342592
Bailly=48.8373,2.0740 87710780
Bains-les-Bains=47.9811,6.2953 87144147
Baisieux=50.6185,3.2348 87286872
Balagny Saint-Épin=49.2942,2.3442 87313569
Balbigny=45.8179,4.1874 87726869
Ballan-Miré=47.3370,0.6189 87571604
Ballancourt-sur-Essonne=48.5321,2.3713 87681437
Balsièges=44.4820,3.4561 87111864
Banassac - La Canourgue=44.4478,3.1959 87783324
Bandol=43.1403,5.7501 87755223
Bannalec=47.9267,-3.7065 87474189
Bantzenheim=47.8110,7.5039 87182840
Banyuls-sur-Mer=42.4830,3.1250 87784298
Bar-le-Duc=48.7733,5.1668 87175042
Bar-sur-Aube=48.2385,4.7067 87118299
Baraqueville Carcenac Peyralès=44.2704,2.4275 87615757
Barentin=49.5491,0.9535 87411264
Barjac=44.4993,3.4110 87783563
Baroncourt=49.2845,5.6997 87192658
Barr=48.4033,7.4565 87214247
Barsac=44.6054,-0.3216 87582759
Bartenheim=47.6349,7.4873 87182113
Bas - Monistrol-sur-Loire=45.2976,4.1396 87726778
Bas Évette=47.6810,6.8068 87184200
Base Aérienne=47.3202,1.6819 87699223
Basse-Ham=49.3806,6.2349 87191601
Bassens=44.9013,-0.5223 87581850
Batz-sur-Mer=47.2810,-2.4790 87481770
Baule=47.8118,1.6681 87574152
Baume-les-Dames=47.3539,6.3596 87718460
Bauvin - Provin=50.5117,2.9054 87345280
Bayeux=49.2698,-0.6981 87444067
Bayon=48.4680,6.3226 87141218
Bayonne=43.4968,-1.4703 87673004
Bazancourt=49.3612,4.1739 87171462
Baziège=43.4536,1.6205 87611723
Beau Marais=50.9454,1.8983 87317610
Beaucaire=43.8021,4.6471 87775023
Beaugency=47.7784,1.6259 87574160
Beaulieu-sur-Mer=43.7067,7.3315 87756379
Beaumont-le-Roger=49.0742,0.7728 87387183
Beaune=47.0231,4.8484 87713545
Beaurainville=50.4229,1.8953 87317198
Beautiran=44.7010,-0.4502 87582700
Beauvais=49.4265,2.0887 87313510
Beauvoir-sur-Niort=46.1769,-0.4688 87485342
Beauvoisin=43.7245,4.3212 87775809
Bedous=42.9959,-0.6035 87672774
Beillant=45.7008,-0.5265 87491076
Belfort=47.6333,6.8540 87184002
Belfort - Montbéliard TGV=47.5859,6.8977 87300822
Bellac=46.1252,1.0461 87592485
Belle-Isle - Bégard=48.5936,-3.3229 87473165
Bellegarde-sur-Valserine=46.1094,5.8235 87745000
Bellenaves=46.1993,3.0665 87641068
Bellevigny=46.7883,-1.4347 87486142
Belleville=48.8196,6.1019 87141804
Belleville sur Sâone=46.1119,4.7290 87721357
Bellevue=48.8190,2.2297 87393116
Bellignat=46.2381,5.6299 87743526
Belloy - Saint-Martin=49.0981,2.3613 87276550
Belvezet=44.5618,3.7519 87783670
Belvès=44.7774,1.0119 87595876
Belz - Ploemel=47.6525,-3.0722 87476408
Benfeld=48.3735,7.5841 87214122
Bengy-sur-Craon=47.0005,2.7492 87576447
Bergerac=44.8571,0.4892 87584268
Bergues=50.9690,2.4257 87281105
Berlaimont=50.1980,3.8105 87295808
Bernay=49.0871,0.5956 87444299
Bersac-sur-Rivalier=46.0837,1.4322 87592352
Berthelming=48.8096,7.0088 87215335
Bertrichamps=48.4283,6.7912 87141424
Bertry=50.0911,3.4490 87345553
Besançon Franche-Comté TGV=47.3074,5.9532 87300863
Besançon Mouillère=47.2404,6.0339 87718015
Besançon Viotte=47.2470,6.0220 87718007
Beslé=47.6989,-1.8706 87471219
Bessancourt=49.0358,2.2100 87276642
Bessay-sur-Allier=46.4436,3.3606 87696336
Betton=48.1815,-1.6345 87471045
Beuvrages=50.3895,3.5061 87343160
Beuvry lès Béthune=50.5356,2.6924 87342402
Beynes=48.8594,1.8756 87393363
Beynost=45.8339,5.0070 87723544
Biache-Saint-Vaast=50.3163,2.9415 87342097
Biarritz=43.4594,-1.5459 87673400
Bibliothèque François Mitterrand=48.8298,2.3768 87328328
Bidarray Pont Noblia=43.2683,-1.3453 87673699
Bidos=43.1789,-0.6069 87691949
Biganos Facture=44.6374,-0.9662 87582478
Bigny=46.8016,2.3686 87576306
Billy-Montigny=50.4156,2.9121 87345140
Biot=43.6110,7.1261 87757690
Bischheim=48.6118,7.7422 87212308
Bischoffsheim=48.4870,7.4977 87214296
Bischwiller=48.7658,7.8517 87213611
Bitschwiller-lès-Thann=47.8274,7.0785 87182576
Bièvres=48.7513,2.2157 87393546
Blainville - Damelevières=48.5650,6.3870 87141135
Blaisy-Bas=47.3734,4.7411 87713073
Blangy-sur-Bresle=49.9326,1.6259 87313809
Blangy-sur-Ternoise=50.4247,2.1722 87317248
Blanquefort=44.9176,-0.6239 87581728
Blanzy=46.6941,4.3914 87694612
Blois - Chambord=47.5854,1.3238 87574004
Blonville-sur-Mer - Benerville=49.3314,0.0357 87444380
Bléré - La Croix=47.3377,0.9878 87574475
Bogny-sur-Meuse=49.8583,4.7632 87172049
Bohain-en-Vermandois=49.9884,3.4431 87296269
Boigneville=48.3421,2.3790 87684407
Bois-Colombes=48.9135,2.2726 87381079
Bois-d'Oingt - Légny=45.9066,4.5750 87721787
Bois-le-Roi=48.4756,2.6916 87682203
Boisleux-au-Mont=50.2105,2.7719 87342071
Boisseaux=48.2566,1.9728 87543082
Boisset=44.7860,2.2498 87645184
Boissise-le-Roi=48.5293,2.5730 87682518
Boissy-l'Aillerie=49.0760,2.0251 87381152
Bollwiller=47.8570,7.2673 87182709
Bollène La Croisière=44.2715,4.7079 87764357
Bologne=48.1987,5.1342 87142224
Bondy=48.8942,2.4786 87113407
Bonnemain=48.4764,-1.7654 87478065
Bonneval=48.1863,1.3862 87545731
Bonneville=46.0778,6.4165 87746339
Bonnières-sur-Seine=49.0388,1.5822 87415893
Bons-en-Chablais=46.2700,6.3662 87745596
Bonson=45.5222,4.2163 87726414
Boran-sur-Oise=49.1671,2.3625 87276444
Bordeaux Saint-Jean=44.8259,-0.5567 87581009
Bords=45.8945,-0.7985 87491019
Bornel - Belle-Église=49.1947,2.2072 87276717
Bouaye=47.1381,-1.6811 87481200
Boucau=43.5234,-1.4906 87673095
Bouchain=50.2781,3.3319 87345389
Boucoiran-et-Nozières=43.9927,4.1876 87775346
Bouffémont - Moisselles=49.0451,2.3227 87276485
Bougival=48.8542,2.1324 87382440
Boulainvilliers=48.8565,2.2751 87543181
Boulazac=45.1723,0.7726 87725473
Boulogne Tintelleries=50.7273,1.6090 87317016
Boulogne-sur-Mer=50.7157,1.6096 87317586
Boulouris sur Mer=43.4163,6.8083 87757534
Bouray=48.5331,2.2906 87545178
Bourbourg=50.9523,2.1942 87281279
Bourg-Bruche=48.3599,7.1372 87214775
Bourg-Madame=42.4324,1.9487 87784876
Bourg-Saint-Maurice=45.6190,6.7713 87741793
Bourg-en-Bresse=46.2004,5.2151 87743005
Bourges=47.0941,2.3943 87576207
Bourgneuf-en-Retz=47.0470,-1.9552 87481242
Bourgoin-Jallieu=45.5840,5.2734 87723429
Bourgtheroulde - Thuit-Hébert=49.3174,0.8383 87415323
Bournezeau=46.6518,-1.1806 87486324
Bourron-Marlotte - Grez=48.3327,2.6925 87684118
Boussay - La Bruffière=47.0506,-1.1828 87481176
Boussens=43.1796,0.9725 87611095
Boussy-Saint-Antoine=48.6809,2.5327 87682138
Bouthéon=45.5246,4.2777 87726216
Boutigny-sur-Essonne=48.4350,2.3764 87681478
Boves=49.8462,2.3981 87313213
Boën-sur-Lignon=45.7414,4.0052 87726471
Bram=43.2441,2.1191 87615054
Brandérion=47.7823,-3.1940 87476242
Brassac-les-Mines - Sainte-Florine=45.4142,3.3302 87734244
Brax - Léguevin=43.6149,1.2369 87611822
Brazey-en-Plaine=47.1315,5.2121 87713644
Brebières=50.3362,3.0142 87345108
Breil-sur-Roya=43.9440,7.5163 87756833
Breitenbach=48.0285,7.1041 87182659
Bressuire=46.8384,-0.4963 87487249
Brest=48.3881,-4.4789 87474007
Breteil=48.1406,-1.8972 87471102
Bretenoux - Biars=44.9274,1.8437 87594762
Breteuil=49.6264,2.3845 87313247
Bretigny - Norges=47.3900,5.1106 87712265
Bretoncelles=48.4327,0.8924 87394270
Bretteville - Norrey=49.2034,-0.5127 87444042
Breuil - Romain=49.3084,3.7665 87171322
Breuillet - Bruyères-le-Châtel=48.5772,2.1917 87545483
Breuillet Village=48.5648,2.1712 87545491
Briançon=44.8899,6.6330 87763607
Briare=47.6464,2.7337 87696088
Brignac=45.8636,1.4406 87592063
Brignais=45.6738,4.7637 87722728
Brignoud=45.2625,5.9015 87747451
Brimeux=50.4470,1.8314 87317180
Brion - Montréal-la-Cluse=46.1757,5.5585 87131961
Brionne=49.1964,0.7115 87415364
Brioude=45.3006,3.3786 87734269
Briouze=48.7019,-0.3682 87448084
Brive-la-Gaillarde=45.1526,1.5287 87594002
Broons=48.3333,-2.2357 87473074
Brou=48.2158,1.1607 87394452
Broye=46.8619,4.2961 87694166
Bruges=44.8870,-0.6094 87581736
Brumath=48.7331,7.7004 87212134
Brunoy=48.6991,2.5064 87682120
Brunémont=50.2783,3.1454 87345439
Bruyères=48.2049,6.7188 87144154
Bruyères-sur-Oise=49.1552,2.3260 87276451
Bruz=48.0286,-1.7518 87471037
Bréauté - Beuzeville=49.6034,0.4175 87413344
Brélidy - Plouëc=48.6692,-3.1963 87473827
Brétigny-sur-Orge=48.6067,2.3024 87545194
Bréval=48.9434,1.5419 87381624
Bueil=48.9254,1.4436 87387092
Bugeat=45.6006,1.9248 87592162
Buire-sur-l'Ancre=49.9648,2.5982 87316067
Bully - Grenay=50.4484,2.7332 87342105
Buno - Gironville=48.3708,2.3871 87681510
Busigny=50.0397,3.4461 87296244
Bussac-Forêt=45.2119,-0.3682 87491191
Busseau sur Creuse=46.1230,2.0229 87597708
Bussière-Galant=45.6076,1.0261 87592741
Buzy en Béarn=43.1483,-0.4559 87672634
Byans-sur-Doubs=47.1185,5.8521 87718122
Bègles=44.7995,-0.5552 87581801
Béard=46.8652,3.3180 87696468
Bécon les Bruyères=48.9059,2.2684 87382002
Bédarieux=43.6087,3.1496 87781609
Bédarrides=44.0408,4.8931 87765198
Bénesse-Maremne=43.6277,-1.3699 87673285
Bénestroff=48.9066,6.7527 87192302
Béning-lès-Saint-Avold=49.1380,6.8283 87193250
Bétaille=44.9424,1.7344 87594747
Béthune=50.5214,2.6406 87342006
Béziers=43.3363,3.2189 87781005
Cadaujac=44.7521,-0.5376 87582684
Caen=49.1764,-0.3476 87444000
Caffiers=50.8501,1.8120 87317321
Cagnes-sur-Mer=43.6581,7.1486 87756320
Cahors=44.4493,1.4333 87613000
Calais=50.9535,1.8508 87317263
Calais - Fréthun=50.9012,1.8109 87281071
Callac=48.4062,-3.4198 87473546
Calonne-Ricouart=50.4827,2.4812 87342543
Cambo-les-Bains=43.3656,-1.3967 87673657
Cambrai=50.1766,3.2412 87345520
Campagnac - Saint-Geniez=44.4220,3.0664 87783340
Cannes=43.5538,7.0197 87757625
Cannes La Bocca=43.5488,6.9866 87757617
Cantin=50.3125,3.1219 87345413
Cap-d'Ail=43.7205,7.3943 87756395
Capdenac=44.5782,2.0780 87613109
Capvern=43.1033,0.3296 87671156
Carbonne=43.2982,1.2125 87611061
Carcassonne=43.2180,2.3518 87615286
Carentan=49.3025,-1.2449 87447243
Carhaix-Plouguer=48.2780,-3.5622 87473504
Carignan=49.6286,5.1685 87172353
Carmaux=44.0488,2.1524 87615625
Carnoles=43.7620,7.4814 87756478
Carnoules=43.2974,6.1863 87755371
Carnoët - Locarn=48.3405,-3.4909 87473561
Carpentras=44.0499,5.0441 87765735
Carry-le-Rouet=43.3366,5.1536 87753566
Casino Lacroix Laval=45.7878,4.7309 87208553
Cassel=50.7876,2.4600 87281139
Cassis=43.2341,5.5531 87751776
Castelnau-d'Estrétefonds=43.7862,1.3418 87611665
Castelnaudary=43.3123,1.9504 87615039
Castelsarrasin=44.0404,1.1144 87611897
Castillon-la-Bataille=44.8570,-0.0407 87584136
Castres=43.5991,2.2312 87615468
Cattenières=50.1281,3.3338 87345587
Caudrot=44.5801,-0.1453 87582841
Caudry=50.1115,3.4098 87345561
Caudéran Mérignac=44.8429,-0.6274 87581538
Caulnes=48.2844,-2.1556 87473066
Caussade=44.1623,1.5337 87613356
Cavaillon=43.8346,5.0436 87765503
Cavignac=45.1052,-0.3822 87491217
Cazères=43.2128,1.0831 87611079
Ceilhes - Roqueredonde=43.8123,3.1552 87781542
Cenon=44.8563,-0.5336 87581595
Cerbère=42.4418,3.1634 87785006
Cercottes=47.9862,1.8850 87543033
Cercy-la-Tour=46.8579,3.6452 87696492
Cergy Préfecture=49.0364,2.0798 87381905
Cergy Saint-Christophe=49.0496,2.0344 87382499
Cergy le Haut=49.0485,2.0119 87382655
Cerizay=46.8177,-0.6690 87487280
Cernay (Haut-Rhin)=47.8020,7.1737 87182410
Cernay (Val-d'Oise)=48.9854,2.2568 87276063
Cessieu=45.5612,5.3761 87723452
Cesson=48.5656,2.5938 87682161
Cesson-Sévigné=48.1128,-1.6021 87334490
Ceyzériat=46.1835,5.3258 87743302
Chabenet=46.6265,1.5077 87597112
Chabris=47.2550,1.6459 87576223
Chagny=46.9073,4.7497 87713578
Chaingy Fourneaux Plage=47.8771,1.7824 87574111
Chalais=45.2708,0.0436 87583690
Challans=46.8440,-1.8719 87481390
Chalon-sur-Saône=46.7816,4.8435 87725002
Chalonnes-sur-Loire=47.3431,-0.7431 87484204
Chamalières-sur-Loire=45.2047,3.9909 87734731
Chamarande=48.5142,2.2159 87545152
Chambly=49.1636,2.2405 87276725
Chamborigaud=44.3002,3.9793 87775221
Chambourg-sur-Indre=47.1822,0.9648 87571463
Chambéry - Challes-les-Eaux=45.5713,5.9195 87741009
Chamelet=45.9816,4.5069 87721829
Chamonix Aiguille du Midi=45.9199,6.8667 87462085
Chamonix-Mont-Blanc=45.9228,6.8736 87746784
Chamousset=45.5576,6.2067 87741231
Champ de Courses d'Enghien=48.9798,2.2919 87276030
Champ de Mars Tour Eiffel=48.8551,2.2892 87393058
Champagne-Ardenne TGV=49.2148,3.9946 87171926
Champagne-sur-Oise=49.1357,2.2416 87276519
Champagne-sur-Seine=48.4065,2.7992 87682450
Champagney=47.7031,6.7013 87185348
Champagnole=46.7493,5.9100 87715326
Champagnole Paul-Émile Victor=46.7425,5.9198 87352047
Champagné=48.0197,0.3352 87396275
Champbenoist - Poigny=48.5456,3.2874 87115873
Champigneulles=48.7350,6.1691 87141085
Champigny sur Yonne=48.3237,3.1306 87683128
Champlan=48.7080,2.2807 87725457
Champs - Saint-Bris=47.7388,3.6035 87683615
Champtocé-sur-Loire=47.4102,-0.8686 87484352
Chanac=44.4740,3.3454 87783530
Changis - Saint-Jean=48.9594,3.0254 87116509
Chanteloup-les-Vignes=48.9710,2.0277 87381475
Chantenay=47.1971,-1.5944 87481051
Chantenay-Saint-Imbert=46.7283,3.1721 87696302
Chantilly - Gouvieux=49.1872,2.4598 87276113
Chantonnay=46.6898,-1.0544 87486332
Chapeauroux=44.8380,3.7419 87734343
Chaponost=45.6985,4.7643 87722710
Chaponval=49.0695,2.1424 87276162
Charbonnières-les-Bains=45.7821,4.7359 87721530
Charleville-Mézières=49.7679,4.7250 87172007
Charmes=48.3785,6.3015 87144055
Chars=49.1627,1.9367 87381194
Chartres=48.4482,1.4813 87394007
Chartrettes=48.4871,2.6950 87682419
Chasse-sur-Rhône=45.5824,4.7948 87722561
Chasseneuil-du-Poitou=46.6518,0.3730 87575225
Chasseradès=44.5540,3.8399 87775148
Chauffailles=46.2075,4.3454 87694778
Chaugey=47.0872,5.2552 87712679
Chaulnes=49.8076,2.8011 87313478
Chaumont=48.1098,5.1346 87142000
Chaumont-en-Vexin=49.2614,1.8727 87381228
Chauny=49.6112,3.2235 87296616
Chaux-des-Crotenay=46.6546,5.9439 87715383
Chaville - Vélizy=48.7998,2.1845 87393173
Chaville Rive Droite=48.8121,2.1879 87382333
Chaville Rive Gauche=48.8047,2.1882 87393207
Chazay - Marcilly=45.8730,4.7252 87721415
Chedde=45.9263,6.7198 87746701
Cheilly-lès-Maranges=46.8925,4.6758 87694398
Chelles - Gournay=48.8741,2.5825 87116111
Chemilly - Appoigny=47.8972,3.5544 87683532
Chemillé-en-Anjou=47.2177,-0.7320 87484246
Chemin d'Antony=48.7481,2.3126 87546317
Chenevières=48.5195,6.6326 87141382
Chenonceaux=47.3306,1.0661 87574491
Cherbourg-en-Cotentin=49.6335,-1.6215 87444877
Chessy=45.8855,4.6223 87721761
Chevaigné=48.2089,-1.6308 87471458
Chevillon=48.5246,5.1118 87175117
Chevilly=48.0266,1.8793 87543041
Chevrières=49.3373,2.6828 87276311
Chilly-Mazarin=48.7004,2.3082 87393637
Chindrieux=45.8034,5.8469 87741116
Chinon=47.1630,0.2515 87571687
Chirac=44.5247,3.2638 87783290
Chissay-en-Touraine=47.3349,1.1333 87574848
Chocques=50.5382,2.5647 87342220
Choisy-le-Roi=48.7640,2.4111 87545285
Cholet=47.0657,-0.8696 87484303
Chorges=44.5458,6.2719 87763425
Chouzy-sur-Cisse=47.5203,1.2478 87574301
Châbons=45.4384,5.4281 87747212
Châlons-en-Champagne=48.9553,4.3487 87174003
Château-Arnoux-Saint-Auban=44.0616,5.9974 87751230
Château-Gaillard=48.1417,1.9128 87543066
Château-Renault=47.5878,0.9015 87574665
Château-Thierry=49.0382,3.4095 87116582
Château-du-Loir=47.6834,0.4149 87396606
Château-l'Évêque=45.2446,0.6882 87595165
Châteaubourg=48.1064,-1.4052 87471524
Châteaubriant=47.7175,-1.3715 87590372,87481648
Châteaudun=48.0735,1.3381 87545756
Châteaulin=48.2016,-4.0943 87474064
Châteauneuf - Bujaleuf=45.7593,1.6453 87592105
Châteauneuf-sur-Charente=45.5998,-0.0502 87491506
Châteauneuf-sur-Cher=46.8568,2.3104 87576298
Châteauroux=46.8097,1.6995 87597005
Châtel - Nomexy=48.3072,6.3878 87144071
Châtel-Censoir=47.5378,3.6350 87696856
Châtelaillon-Plage=46.0783,-1.0909 87485110
Châtelaudren - Plouagat=48.5332,-2.9747 87473140
Châtellerault=46.8186,0.5493 87575142
Châtillon d'Azergues=45.8752,4.6451 87721753
Chézy-sur-Marne=48.9919,3.3645 87116574
Cinq-Mars-la-Pile=47.3452,0.4605 87571836
Cintegabelle=43.3054,1.5204 87611376
Cires-lès-Mello=49.2718,2.3602 87313551
Ciry-le-Noble=46.6041,4.2997 87694646
Civrieux-d'Azergues=45.8592,4.7182 87721746
Cize - Bolozon=46.2135,5.4541 87743344
Clacy - Mons=49.5439,3.5767 87296178
Clamart=48.8138,2.2733 87391565
Clamecy=47.4667,3.5208 87696807
Clelles - Mens=44.8272,5.6051 87747626
Clermont La Pardieu=45.7669,3.1342 87782607
Clermont La Rotonde=45.7681,3.0910 87396895
Clermont de l'Oise=49.3853,2.4177 87313304
Clermont-Ferrand=45.7789,3.1005 87734004
Clerval=47.3967,6.4921 87184622
Clichy - Levallois=48.8968,2.2982 87381129
Clisson=47.0861,-1.2862 87481440
Cloyes-sur-le-Loir=47.9921,1.2434 87574509
Cluses=46.0614,6.5827 87746370
Clères=49.5990,1.1062 87411819
Coarraze - Nay=43.1818,-0.2416 87672139
Coat Guégan=48.4803,-3.2738 87473579
Cognac=45.6847,-0.3261 87491449
Coignières=48.7438,1.9208 87393272
Collioure=42.5269,3.0782 87784256
Collonges - Fontaines=45.8291,4.8466 87721225
Collonges-lès-Premières=47.2213,5.2653 87713321
Colmar=48.0732,7.3470 87182014
Colmar Mésanges=48.0860,7.3337 87402297
Colmar Saint-Joseph=48.0816,7.3453 87181222
Colombes=48.9238,2.2594 87381087
Colombier-Fontaine=47.4555,6.6890 87184556
Colomiers=43.6037,1.3342 87611467
Colomiers Lycée International=43.6163,1.3141 87611921
Combourg=48.4161,-1.7279 87478057
Combs-la-Ville - Quincy=48.6672,2.5478 87682146
Commentry=46.2951,2.7399 87641415
Commercy=48.7657,5.5886 87175257
Compans=48.9916,2.6653 87272047
Compiègne=49.4220,2.8237 87276691
Conches-en-Ouche=48.9624,0.9379 87387159
Condat - Le Lardin=45.1267,1.2267 87594382
Condé-sur-Huisne=48.3835,0.8487 87394288
Conflans - Jarny=49.1663,5.8682 87192666
Conflans Fin d'Oise=48.9893,2.0747 87381459
Conflans-Sainte-Honorine=48.9965,2.0978 87381897
Conlie=48.1273,-0.0114 87396218
Connerré - Beillé=48.0735,0.4869 87396309
Contrexéville=48.1796,5.8906 87144287
Corbehem=50.3429,3.0405 87345116
Corbeil-Essonnes=48.6140,2.4740 87681007
Corbie=49.9116,2.4997 87313056
Corbigny=47.2548,3.6773 87696617
Corcy=49.2551,3.2157 87272286
Cordemais=47.3022,-1.8467 87481820
Cordes - Vindrac=44.0672,1.9002 87613802
Corgoloin=47.0842,4.9171 87713537
Cormeilles-en-Parisis=48.9686,2.1936 87381863
Cormery=47.2625,0.8340 87571430
Cornil=45.2152,1.6978 87594481
Coron de Méricourt=50.4150,2.8854 87345132
Corps-Nuds=47.9852,-1.5755 87471326
Corrèze=45.3295,1.8811 87594119
Corseul - Languenan=48.4961,-2.1414 87478180
Cosne-Cours-sur-Loire=47.4140,2.9320 87696146
Coucy-lès-Eppes=49.5563,3.7748 87171769
Coudekerque-Branche=51.0177,2.3751 87281402
Couffoulens - Leuc=43.1555,2.3162 87615120
Couilly - Saint-Germain - Quincy=48.8830,2.8541 87116731
Coulanges-sur-Yonne=47.5271,3.5472 87696831
Coulommiers=48.8080,3.0823 87116301
Courbevoie=48.8983,2.2480 87382200
Courcay - Tauxigny=47.2377,0.8679 87571448
Courcelles-le-Comte=50.1694,2.7880 87342063
Courcelles-sur-Nied=49.0634,6.3110 87192211
Courcy - Brimont=49.3296,4.0135 87171710
Coursan=43.2337,3.0510 87781161
Courtalain - Saint-Pellerin=48.0736,1.1270 87394494
Courthézon=44.0899,4.8882 87765180
Courville-sur-Eure=48.4512,1.2348 87394221
Cousance=46.5354,5.3868 87718270
Coutances=49.0429,-1.4417 87447110
Coutras=45.0366,-0.1317 87584516
Couzon-au-Mont-d'Or=45.8487,4.8295 87721241
Couëron=47.2220,-1.7235 87481804
Cramoisy=49.2566,2.4049 87313544
Cransac=44.5230,2.2719 87613232
Cravant - Bazarnes=47.6785,3.6812 87683649
Creil=49.2638,2.4692 87276006
Crest=44.7302,5.0161 87761783
Croix - Wasquehal=50.6786,3.1380 87286716
Croix L'Allumette=50.6872,3.1517 87281055
Croix Sainte=43.4088,5.0196 87753491
Croix du Prince=43.2857,-0.3791 87672600
Cros de Cagnes=43.6605,7.1671 87756338
Crouy=49.4037,3.3569 87271874
Crouy-sur-Ourcq=49.0918,3.0631 87116640
Crécy-la-Chapelle=48.8594,2.9057 87116772
Crépieux la Pape=45.8038,4.8923 87723502
Crépy - Couvron=49.6233,3.5167 87296152
Crépy-en-Valois=49.2312,2.8865 87271593
Créteil Pompadour=48.7715,2.4353 87608802
Crêches-sur-Saône=46.2462,4.7840 87725713
Cubzac-les-Ponts=44.9729,-0.4591 87491266
Cuers - Pierrefeu=43.2364,6.0857 87755355
Cugand=47.0583,-1.2533 87481457
Cuinchy=50.5220,2.7474 87342410
Culmont - Chalindrey=47.8101,5.4432 87142125
Culoz=45.8433,5.7788 87741074
Cérons=44.6323,-0.3405 87582742
Dachstein=48.5429,7.5330 87214551
Dambach-la-Ville=48.3216,7.4356 87214213
Damiatte - Saint-Paul=43.6566,1.9734 87615484
Dammartin - Juilly - Saint-Mard=49.0322,2.6989 87271536
Dangé-Saint-Romain=46.9378,0.6088 87575126
Danjoutin=47.6175,6.8692 87700146
Dannemarie=47.6276,7.1249 87182253
Dannemarie - Velesmes=47.2039,5.8738 87718312
Dannes - Camiers=50.5759,1.6148 87317081
Daours=49.8993,2.4591 87315044
Dardilly Le Jubin=45.8151,4.7613 87721449
Dardilly Les Mouilles=45.7967,4.7600 87721480
Darsac=45.1421,3.7366 87734673
Dax=43.7205,-1.0503 87673202
Decize=46.8374,3.4673 87696484
Delle=47.5059,7.0096 87184440
Deluz=47.2925,6.1997 87718429
Denain=50.3345,3.3887 87343459
Dettwiller=48.7519,7.4652 87212183
Deuil - Montmagny=48.9759,2.3378 87276345
Deville=49.8796,4.7072 87172064
Die=44.7583,5.3632 87761841
Diemeringen=48.9405,7.1853 87215665
Dieppe=49.9218,1.0811 87415018
Dieulouard=48.8434,6.0715 87141812
Dieupentale=43.8655,1.2760 87611681
Digoin=46.4852,3.9877 87694695
Dijon=47.3234,5.0272 87713040
Dijon Porte Neuve=47.3228,5.0549 87713008
Dinan=48.4568,-2.0535 87478164
Dingé=48.3507,-1.6860 87478040
Dirinon=48.3926,-4.2855 87474015
Dissay=46.7035,0.4210 87575191
Dives-sur-Mer - Cabourg=49.2865,-0.1075 87444414
Dives-sur-Mer Port Guillaume=49.2911,-0.1008 87337378
Dol-de-Bretagne=48.5442,-1.7505 87478073
Dole=47.0961,5.4881 87713412
Dombasle-sur-Meurthe=48.6233,6.3435 87141119
Domblans - Voiteur=46.7628,5.5977 87718213
Domfront-en-Champagne=48.1077,0.0263 87396200
Dommartin - Lissieu=45.8398,4.7345 87721738
Dommartin - Remiencourt=49.7997,2.3927 87316109
Domont=49.0327,2.3375 87276436
Dompierre Sept Fons=46.5263,3.6749 87696427
Dompierre-sur-Helpe=50.1461,3.8711 87295774
Don - Sainghin=50.5518,2.9146 87286435
Donchery=49.6981,4.8748 87172239
Donges=47.3151,-2.0724 87481721
Donjeux=48.3659,5.1482 87142273
Donzère=44.4434,4.7046 87764290
Dordives=48.1472,2.7629 87684233
Dorlisheim=48.5250,7.4931 87214338
Dormans=49.0792,3.6417 87171512
Douai=50.3717,3.0900 87345009
Dourdan=48.5335,2.0096 87545525
Dourdan La Forêt=48.5353,1.9949 87540179
Dourges=50.4319,2.9870 87345165
Drancy=48.9330,2.4550 87271403
Drap - Cantaron=43.7600,7.3169 87756775
Drefféac=47.4818,-2.0504 87476770
Dreuil-lès-Amiens=49.9144,2.2309 87316075
Dreux=48.7315,1.3702 87393488
Drusenheim=48.7659,7.9478 87212357
Druye=47.3070,0.5355 87571612
Dugny - La Courneuve T11=48.9439,2.4115 87697342
Dunkerque=51.0305,2.3690 87281006
Duppigheim=48.5440,7.5868 87214536
Durtol - Nohanent=45.7948,3.0486 87641449
Duttlenheim=48.5454,7.5662 87214544
Dégagnac=44.6535,1.3401 87613174
Ebblinghem=50.7306,2.4091 87281469
Ebersheim=48.3100,7.4945 87214106
Ecully - Tassin=45.7657,4.7795 87721506
Eichhoffen=48.3825,7.4496 87214239
Einvaux=48.5035,6.3933 87141200
Elbeuf - Saint-Aubin=49.3028,1.0099 87411173
Elne=42.5971,2.9636 87784207
Embrun=44.5670,6.4968 87763466
Enghien-les-Bains=48.9731,2.3070 87276022
Ennevelin=50.5493,3.1587 87287276
Entraigues-sur-la-Sorgue=44.0054,4.9227 87765826
Entzheim Aéroport=48.5470,7.6279 87214528
Epfig=48.3638,7.4504 87214221
Erdre Active=47.2829,-1.5446 87590356
Ermont - Eaubonne=48.9803,2.2718 87534131,87276055
Ermont Halte=48.9898,2.2632 87276584
Erstein=48.4230,7.6388 87214148
Esbly=48.9031,2.8106 87116327
Escalquens=43.5171,1.5423 87611707
Escaudœuvres=50.1918,3.2755 87345496
Esches=49.2125,2.1708 87272096
Esquelbecq=50.8894,2.4122 87281113
Essonnes Robinson=48.6061,2.4637 87681601
Estressin=45.5403,4.8683 87722579
Estrées-Saint-Denis=49.4382,2.6424 87313387
Esvres sur Indre=47.2841,0.7817 87571422
Eu=50.0542,1.4168 87317537
Eymoutiers Vassivière=45.7398,1.7412 87592121
Farbus=50.3576,2.8310 87342527
Faremoutiers - Pommeuse=48.8085,2.9931 87116277
Farschviller=49.0879,6.9081 87193524
Farébersviller=49.1182,6.8619 87193516
Faubourg d'Orléans=47.3670,1.7404 87576173
Faulquemont=49.0453,6.6040 87193359
Fegersheim - Lipsheim=48.4906,7.6725 87212266
Fellering=47.8976,6.9871 87182626
Ferrières - Fontenay=48.0965,2.7726 87684241
Feuquières - Broquiers=49.6546,1.8305 87313742
Feurs=45.7442,4.2306 87726877
Feyzin=45.6659,4.8531 87722538
Figeac=44.6035,2.0374 87613091
Firminy=45.3916,4.2864 87726729
Fismes=49.3107,3.6821 87171330
Flavy-le-Martel=49.7187,3.1905 87296871
Flaxlanden=47.6987,7.3045 87181040
Flers=48.7448,-0.5732 87448001
Fleurieux-sur-l'Arbresle=45.8450,4.6604 87721563
Fleurville - Pont-de-Vaux=46.4509,4.8841 87725663
Flez-Cuzy - Tannay=47.3631,3.6150 87696633
Foix=42.9697,1.6071 87611616
Folligny=48.8299,-1.4072 87447649
Fons - Saint-Mamert=43.9073,4.2067 87775379
Font-Romeu-Odeillo-Via=42.4912,2.0384 87784819
Fontaine-le-Port=48.4871,2.7514 87682427
Fontainebleau - Avon=48.4164,2.7263 87682211
Fontaines - Mercurey=46.8512,4.7751 87713586
Fontan - Saorge=43.9966,7.5516 87756858
Fontenay-le-Fleury=48.8074,2.0405 87393405
Fontenoy-sur-Moselle=48.7117,5.9804 87141051
Fontpédrouse=42.5138,2.1887 87784769
Forbach=49.1892,6.9013 87193003
Formerie=49.6542,1.7229 87313833
Fors=46.2345,-0.4069 87485326
Fos-sur-Mer=43.4280,4.9746 87753442
Foucart - Alvimare=49.6083,0.5970 87413377
Fouday=48.4249,7.1874 87214734
Foug=48.6793,5.7913 87141036
Fougeray - Langon=47.7298,-1.8511 87471201
Fougeré=46.6653,-1.2320 87486316
Fouilloy=49.7366,1.8260 87313841
Fouquereuil=50.5255,2.6074 87342204
Fourchambault=47.0190,3.0874 87696229
Fourmies=50.0154,4.0536 87295048
Foëcy=47.1757,2.1625 87576108
Fraisses - Unieux=45.3948,4.2610 87726737
Franchet d'Esperey=49.2425,4.0139 87417444
Francheville=45.7336,4.7694 87722702
Franconville - Le Plessis-Bouchard=48.9936,2.2351 87276071
Franois=47.2274,5.9375 87718304
Frasne=46.8576,6.1578 87715136
Freinville Sevran=48.9266,2.5190 87113894
Fresnoy-le-Grand=49.9502,3.4327 87296293
Fretin=50.5599,3.1495 87286641
Fromental=46.1716,1.4324 87592360
Froncles Buxières=48.2967,5.1416 87142240
Frontenex=45.6305,6.3141 87741629
Frontignan=43.4449,3.7587 87773556
Frouard=48.7555,6.1441 87141077
Frynaudour=48.7276,-3.1285 87473876
Fréjus=43.4320,6.7329 87757500
Frénouville - Cagny=49.1411,-0.2603 87444182
Frépillon=49.0462,2.1972 87276659
Fréteval - Morée=47.8919,1.2118 87574533
Frévin-Capelle=50.3473,2.6338 87342212
Fumay=49.9860,4.6926 87172098
Futuroscope=46.6699,0.3772 87324095
Fécamp=49.7593,0.3753 87413542
Fépin=50.0235,4.7266 87172874
Gadagne=43.9297,4.9568 87765446
Gagny=48.8831,2.5271 87113514
Gaillac=43.9060,1.8949 87615252
Gaillon - Aubevoye=49.1746,1.3525 87415620
Gallargues-le-Montueux=43.7162,4.1715 87775130
Gallieni Cancéropôle=43.5731,1.4196 87497461
Galuzot=46.6421,4.3301 87694638
Gambsheim=48.6949,7.8792 87212332
Gan=43.2336,-0.3915 87672618
Gandrange - Amnéville=49.2608,6.1359 87191742
Gannat=46.0976,3.2048 87732404
Gannes=49.5723,2.4370 87313262
Gap=44.5637,6.0856 87763003
Garancières - La Queue=48.8106,1.7648 87393439
Garches - Marnes-la-Coquette=48.8384,2.1869 87382259
Garchizy=47.0430,3.0859 87691436
Gardanne=43.4560,5.4633 87751420
Gardonne=44.8348,0.3319 87584235
Gargan=48.9082,2.5171 87113860
Gargenville=48.9832,1.8089 87381566
Garges - Sarcelles=48.9766,2.3908 87276196
Gauriaguet=45.0543,-0.3993 87491225
Gazeran=48.6259,1.7719 87393348
Gazinet Cestas=44.7722,-0.6995 87582403
Geispolsheim=48.5191,7.6844 87212258
Gemeaux=47.4785,5.1293 87713842
Genlis=47.2446,5.2234 87713313
Gennevilliers=48.9337,2.3070 87271205
Germaine=49.1278,4.0229 87171587
Gertwiller=48.4134,7.4663 87214254
Gerzat=45.8336,3.1431 87734046
Gestel=47.8030,-3.4431 87476309
Gevrey-Chambertin=47.2275,4.9991 87713503
Gien=47.6991,2.6362 87684290
Gignac - Cressensac=45.0146,1.4832 87594325
Gilley=47.0501,6.4926 87718577
Gilly-sur-Loire=46.5370,3.7822 87694869
Gimont Cahuzac=43.6331,0.8676 87611772
Gironde-sur-Dropt=44.5833,-0.0920 87582858
Gisors=49.2851,1.7846 87381244
Givet=50.1403,4.8180 87172130
Givors=45.5849,4.7661 87722405
Givors Canal=45.5958,4.7726 87722439
Gièvres=47.2788,1.6678 87576876
Golfe Juan Vallauris=43.5665,7.0736 87757641
Goncelin=45.3419,5.9741 87747477
Gonfaron=43.3172,6.2818 87755397
Gorges=47.1001,-1.3059 87481432
Gourdon=44.7419,1.3892 87613141
Gourland=48.5610,-3.1668 87473801
Gournay - Ferrières=49.4814,1.7381 87381293
Goussainville=49.0241,2.4632 87276246
Goxwiller=48.4328,7.4787 87214270
Graffenstaden=48.5324,7.6898 87212241
Graffenwald=47.7808,7.2248 87181131
Gragnague=43.6962,1.5677 87615377
Gramat=44.7734,1.7223 87613059
Grand Bourg=48.6480,2.4359 87681353
Grand-Combe la Pise=44.2098,4.0330 87775254
Grande-Synthe=51.0027,2.3134 87281311
Grandvillars=47.5376,6.9785 87184432
Grandvilliers=49.6594,1.9385 87313734
Granville=48.8385,-1.5878 87447680
Grasse=43.6533,6.9255 87757724
Gravelines=50.9787,2.1233 87281246
Gravigny Balizy=48.6852,2.3178 87393645
Grenoble=45.1915,5.7146 87747006
Grenoble Universités - Gières=45.1849,5.7847 87747402
Gresswiller=48.5333,7.4247 87214593
Gretz-Armainvilliers=48.7454,2.7288 87116012
Grigny Centre=48.6534,2.3958 87681379
Grigny le Sablon=45.6073,4.7961 87722298
Grisolles=43.8270,1.3023 87611673
Groisy - Thorens-Glières=46.0111,6.1757 87746248
Gros Noyer Saint-Prix=48.9968,2.2588 87276592
Groslay=48.9846,2.3536 87276360
Grésy-sur-Aix=45.7245,5.9222 87746107
Grésy-sur-Isère=45.5944,6.2589 87741611
Guichen - Bourg-des-Comptes=47.9351,-1.7602 87471151
Guignicourt=49.4349,3.9613 87171736
Guillerval=48.3744,2.0599 87545129
Guimiliau=48.4853,-3.9996 87474296
Guingamp=48.5557,-3.1433 87473207
Gujan-Mestras=44.6405,-1.0691 87582619
Gundershoffen=48.9053,7.6535 87213223
Gunsbach - Griesbach=48.0415,7.1748 87182386
Guérard - La Celle-sur-Morin=48.8106,2.9548 87116269
Guéret=46.1742,1.8794 87597609
Guéthary=43.4253,-1.6099 87673459
Génelard=46.5812,4.2380 87694653
Génolhac=44.3472,3.9516 87775213
Générac=43.7324,4.3435 87775791
Habsheim=47.7377,7.4180 87182089
Hachette=50.1583,3.7435 87297523
Hagondange=49.2536,6.1645 87191114
Haguenau=48.8134,7.7827 87213058
Halsou - Larressore=43.3781,-1.4279 87673640
Haluchère Batignolles=47.2491,-1.5224 87590331
Ham=49.7398,3.0705 87313494
Ham-en-Artois=50.5900,2.4658 87342261
Hangest-sur-Somme=49.9822,2.0661 87313114
Harfleur=49.5136,0.1990 87413302
Hargicourt - Pierrepont=49.7139,2.5318 87313338
Hatrize=49.1935,5.9071 87192724
Haubourdin=50.6070,2.9902 87286096
Haussmann Saint-Lazare=48.8748,2.3286 87281899
Haute Picardie TGV=49.8592,2.8319 87313882
Hautmont=50.2540,3.9152 87295568
Hayange=49.3305,6.0724 87191239
Haybes=50.0117,4.7045 87172106
Hazebrouck=50.7250,2.5413 87286302
Heiligenberg - Mollkirch=48.5273,7.3814 87214627
Heilles - Mouchy=49.3405,2.2726 87316398
Heilly=49.9435,2.5397 87316059
Hellemmes=50.6226,3.1149 87286062
Hendaye=43.3531,-1.7817 87677005
Hennebont=47.7990,-3.2857 87476259
Herblay=48.9904,2.1621 87381889
Herchies=49.4880,2.0109 87313692
Hermes - Berthecourt=49.3544,2.2417 87313585
Herny=49.0036,6.4769 87193383
Herrlisheim=48.7279,7.9103 87212340
Herrlisheim-près-Colmar=48.0166,7.3206 87182329
Hesdigneul-lès-Boulogne=50.6609,1.6670 87317107
Hesdin=50.3783,2.0352 87317222
Hettange-Grande=49.4077,6.1567 87191163
Hirson=49.9145,4.0843 87295063
Hirson Écoles=49.9288,4.0861 87324335
Hochfelden=48.7554,7.5724 87212167
Hoelschloch=48.9163,7.8315 87213413
Hoenheim Tram=48.6286,7.7581 87338517
Hoerdt=48.7030,7.7794 87213686
Hoffen=48.9312,7.9336 87213447
Hombourg-Haut=49.1261,6.7743 87193276
Homécourt=49.2183,5.9992 87191692
Houdan=48.7958,1.6027 87393462
Houdemont=48.6455,6.1797 87141473
Houilles - Carrières-sur-Seine=48.9200,2.1851 87386409
Houlgate=49.3001,-0.0772 87444406
Hundling=49.1067,6.9775 87193540
Huriel=46.3714,2.4763 87641217
Hyères=43.1089,6.1242 87755629
Hénin-Beaumont=50.4171,2.9521 87345157
Héricourt=47.5730,6.7692 87184507
Héricy=48.4425,2.7605 87682435
Igney=48.2710,6.3995 87144089
Igney - Avricourt=48.6467,6.8053 87215103
Igny=48.7399,2.2314 87393561
Ille-sur-Têt=42.6682,2.6243 87784561
Illfurth=47.6764,7.2686 87182204
Illiers-Combray=48.3039,1.2449 87394437
Imphy=46.9334,3.2597 87696450
Ingersheim - Cité Scolaire=48.0888,7.2982 87303875
Ingrandes sur Vienne=46.8746,0.5691 87575134
Ingrandes-Le Fresne-sur-Loire=47.4056,-0.9210 87484360
Ingwiller=48.8723,7.4772 87213785
Invalides=48.8619,2.3150 87393033
Irigny Yvours=45.6900,4.8323 87722249
Is-sur-Tille=47.5205,5.1295 87713859
Isbergues=50.6140,2.4628 87342279
Isles - Armentières - Congis=48.9981,3.0073 87116616
Issoire=45.5439,3.2540 87734202
Issou - Porcheville=48.9793,1.7853 87381574
Issoudun=46.9488,1.9858 87597062
Issy Val de Seine=48.8296,2.2636 87393306
Issy-les-Moulineaux=48.8201,2.2593 87393074
Issé=47.6268,-1.4507 87481622
Istres=43.5154,4.9804 87753418
Iteuil=46.4841,0.3168 87577403
Itxassou=43.3240,-1.3956 87673665
Ivry-sur-Seine=48.8144,2.3910 87545301
Iwuy=50.2255,3.3299 87345397
Janzé=47.9554,-1.4975 87471334
Jarnac=45.6711,-0.1778 87491472
Jarrie - Vizille=45.0855,5.7424 87747535
Jarville-la-Malgrange=48.6698,6.2025 87141010
Jaunay-Clan=46.6820,0.3817 87575217
Jaux=49.3868,2.7773 87272013
Javel=48.8462,2.2768 87393066
Jeumont=50.2961,4.0865 87295014
Joigny=47.9738,3.3931 87683243
Joigny-sur-Meuse=49.8337,4.7672 87172031
Joinville=48.4443,5.1435 87175091
Joncet=42.5615,2.3111 87784710
Joncherey=47.5262,6.9988 87700153
Jonchery-sur-Vesle=49.2901,3.8194 87171314
Jonzac=45.4387,-0.4416 87491142
Jouy=48.5103,1.5574 87394155
Jouy-en-Josas=48.7650,2.1635 87393512
Joué-lès-Tours=47.3542,0.6676 87571885
Juan les Pins=43.5709,7.1114 87757666
Juvisy-sur-Orge=48.6892,2.3827 87545244
Juziers=48.9924,1.8458 87381558
Jœuf=49.2250,6.0177 87191700
Kalhausen=49.0351,7.1254 87193664
Ker Lann=48.0430,-1.7398 87159947
Kerhostin=47.5370,-3.1364 87476432
Kerhuon=48.4097,-4.3882 87474213
Kilstett=48.6793,7.8549 87212324
Koenigsmacker=49.3966,6.2736 87191619
Kogenheim=48.3390,7.5353 87214114
Krimmeri Meinau=48.5636,7.7526 87338525
Kruth=47.9240,6.9691 87182642
Kurtzenhouse=48.7419,7.8130 87213660
L'Abbaye=48.9222,2.5169 87113886
L'Aigle=48.7662,0.6200 87444638
L'Aiguille=45.7784,1.2049 87592634
L'Arbresle=45.8333,4.6183 87721431
L'Argentière Les Écrins=44.7910,6.5564 87763557
L'Ariane La Trinité=43.7344,7.3025 87751529
L'Escarène=43.8398,7.3517 87756809
L'Estaque=43.3636,5.3214 87751602
L'Etang les Sablons=48.8723,2.0689 87726109
L'Herbergement - Les Brouzils=46.9069,-1.3712 87486126
L'Hermitage - Mordelles=48.1231,-1.8193 87471060
L'Hôpital-du-Grosbois=47.1691,6.2131 87718528
L'Isle-Adam - Parmain=49.1148,2.2098 87276527
L'Isle-Jourdain=43.6172,1.0898 87611806
L'Isle-d'Abeau=45.6076,5.2197 87761239
L'Isle-sur-la-Sorgue - Fontaine-de-Vaucluse=43.9174,5.0476 87765479
L'Isle-sur-le-Doubs=47.4474,6.5813 87184572
L'Isthme=47.5465,-3.1335 87476275
L'Étang-la-Ville=48.8682,2.0767 87382473
La Barasse=43.2858,5.4845 87635581
La Barre Ormesson=48.9663,2.3169 87271171
La Basse Indre - Saint-Herblain=47.2041,-1.6603 87481069
La Bassée - Violaines=50.5280,2.8048 87342436
La Bastide - Saint-Laurent-les-Bains=44.5935,3.9043 87775171
La Baule Les Pins=47.2835,-2.3648 87481697
La Baule-Escoublac=47.2887,-2.3891 87481754
La Bernerie-en-Retz=47.0833,-2.0341 87481267
La Bohalle=47.4342,-0.4000 87487843
La Bonneville-sur-Iton=48.9885,1.0350 87387142
La Borne Blanche=49.1270,2.5059 87276287
La Brigue=44.0626,7.6056 87756874
La Brillanne - Oraison=43.9248,5.8923 87751271
La Brohinière=48.2135,-2.1105 87471094
La Celle-Saint-Cloud=48.8426,2.1380 87382432
La Chaize-le-Vicomte=46.6768,-1.2821 87486308
La Chapelle Aulnay=47.3086,-1.5415 87590364
La Chapelle Centre=47.2972,-1.5480 87481564
La Chapelle-Saint-Mesmin=47.8929,1.8268 87543371
La Chapelle-sur-Loire=47.2512,0.2185 87571802
La Charité-sur-Loire=47.1799,3.0239 87696195
La Chaumusse - Fort-du-Plasne=46.6049,5.9613 87715391
La Chaussée-Saint-Victor=47.6128,1.3538 87574251
La Ciotat - Ceyreste=43.1996,5.6326 87751784
La Clayette - Baudemont=46.2881,4.2984 87694737
La Coquille=45.5409,0.9744 87592501
La Courneuve - Aubervilliers=48.9242,2.3844 87271304
La Couronne=45.6046,0.1012 87583617
La Couronne Carro=43.3398,5.0517 87753541
La Crau=43.1449,6.0688 87755611
La Croix de Méan=47.3004,-2.1933 87481689
La Crèche=46.3604,-0.2962 87485474
La Douzillère=47.3388,0.6528 87009696
La Défense=48.8931,2.2376 87382218
La Défense Grande Arche RER E=48.8918,2.2386 87731430
La Faloise=49.6965,2.3486 87313239
La Ferté-Alais=48.4849,2.3516 87681452
La Ferté-Bernard=48.1865,0.6397 87396325
La Ferté-Imbault=47.3835,1.9581 87576082
La Ferté-Milon=49.1797,3.1207 87116673
La Ferté-Saint-Aubin=47.7210,1.9324 87543124
La Ferté-sous-Jouarre=48.9507,3.1256 87116517
La Fontaine=50.5661,2.9261 87286427
La Forest-Landerneau=48.4263,-4.3075 87474221
La Fouillouse=45.4978,4.3171 87726232
La Frayère=43.5581,6.9721 87757740
La Fresnais=48.5937,-1.8432 87478081
La Frette - Montigny=48.9804,2.1802 87381871
La Fère=49.6580,3.3698 87296632
La Garde=43.1187,6.0101 87755306
La Garenne-Colombes=48.9094,2.2396 87386003
La Gorp=44.9288,-0.4964 87584755
La Gouesnière - Cancale - Saint-Méloir-des-Ondes=48.6144,-1.9058 87478099
La Grande-Paroisse=48.3788,2.8972 87682476
La Grave d'Ambarès=44.9356,-0.4770 87491274
La Guerche-sur-l'Aubois=46.9477,2.9486 87576470
La Guierche=48.1139,0.1931 87396036
La Haie-Fouassière=47.1616,-1.3922 87481416
La Hisse=48.4961,-2.0037 87478156
La Hume=44.6399,-1.1160 87582635
La Hutte Coulombiers=48.3035,0.1057 87396093
La Jarrie=46.1204,-1.0235 87485185
La Jonchère-Saint-Maurice=45.9945,1.4804 87592337
La Joux=45.9657,6.9102 87746842
La Levade=44.2286,4.0103 87775247
La Loupe=48.4737,1.0109 87394254
La Madeleine=50.6608,3.0726 87286187
La Marche=47.1397,3.0395 87691394
La Membrolle-sur-Choisille=47.4313,0.6408 87571513
La Meyze=45.6213,1.2123 87592808
La Mothe-Achard=46.6069,-1.6596 87486423
La Mothe-Saint-Héray=46.3808,-0.1298 87485508
La Méaugon=48.4996,-2.8439 87473124
La Ménitré=47.3974,-0.2758 87487884
La Norville - Saint-Germain-lès-Arpajon=48.5916,2.2676 87545459
La Pauline Hyères=43.1365,6.0351 87755314
La Penne-sur-Huveaune=43.2847,5.5156 87751743
La Plaine Stade de France - Saint-Denis - Aubervilliers=48.9184,2.3626 87164798
La Pomme=43.2905,5.4413 87751719
La Porcherie=45.5741,1.5383 87592295
La Possonnière=47.3714,-0.6917 87484337
La Poterie=48.0923,-1.6308 87334508
La Redonne Ensuès=43.3345,5.1976 87753574
La Ricamarie=45.4042,4.3607 87726703
La Rivière de Mansac=45.1397,1.3655 87594416
La Rivière-Drugeon=46.8702,6.2133 87715144
La Roche-Maurice=48.4741,-4.2051 87474262
La Roche-sur-Foron=46.0676,6.3039 87746305
La Roche-sur-Yon=46.6721,-1.4356 87486019
La Rochelle=46.1527,-1.1453 87485003
La Rochelle Porte Dauphine=46.1675,-1.1518 87437798
La Réole=44.5797,-0.0306 87582866
La Seyne - Six-Fours=43.1170,5.8770 87755264
La Souterraine=46.2398,1.4922 87592378
La Suze-sur-Sarthe=47.8920,0.0266 87396366
La Taye=48.4078,1.3734 87394403
La Teste-de-Buch=44.6369,-1.1429 87582643
La Tour-de-Salvagny=45.7999,4.7165 87721548
La Tour-du-Pin=45.5603,5.4501 87723478
La Tricherie=46.7288,0.4412 87575183
La Trinité Victor=43.7428,7.3115 87756767
La Valbonne=45.8492,5.1249 87723577
La Verpillière=45.6276,5.1509 87723395
La Verrière=48.7557,1.9437 87393256
La Ville Gozet=46.3498,2.5918 87641191
La Ville-Dieu-du-Temple=44.0355,1.2150 87611459
La Villette Saint-Prest=48.4827,1.5229 87394171
La Wantzenau=48.6652,7.8248 87212316
Labenne=43.5871,-1.4289 87673293
Labergement-Sainte-Marie=46.7763,6.2801 87715219
Laboissière - Le Déluge=49.2885,2.1361 87313676
Labouheyre=44.2106,-0.9209 87582551
Labruguière=43.5426,2.2595 87615526
Labège Innopole=43.5474,1.5130 87612002
Labège Village=43.5305,1.5329 87612028
Lacapelle-Viescamp=44.9202,2.2655 87645150
Lacelle=45.6413,1.8265 87592147
Lachaud Curmilhac=45.1228,3.6105 87731828
Lacourtensourt=43.6639,1.4139 87611434
Lafarge=45.6338,1.1309 87592733
Lagny - Thorigny=48.8822,2.7040 87116319
Laguépie=44.1455,1.9692 87613471
Laifour=49.9113,4.6923 87172072
Laigneville=49.2928,2.4489 87276204
Laigné - Saint-Gervais=47.8740,0.2172 87396556
Laillé=47.9718,-1.7496 87471144
Laissey=47.2987,6.2330 87718437
Lalbenque - Fontanes=44.3332,1.5117 87613323
Lalinde=44.8396,0.7428 87584441
Lamagistère=44.1267,0.8255 87611855
Lamanon=43.7000,5.0913 87753731
Lamballe=48.4661,-2.5115 87473108
Lamonzie-Saint-Martin=44.8450,0.3855 87584243
Lamothe-Landerron=44.5628,0.0451 87582882
Lamothe-Montravel=44.8537,0.0216 87584151
Lamotte-Beuvron=47.5939,2.0225 87543140
Lamure-sur-Azergues=46.0611,4.4921 87721860
Lancerf=48.7619,-3.1181 87473850
Lancey=45.2345,5.8810 87417501
Landas=50.4688,3.2906 87286575
Landaul - Mendon=47.7360,-3.0860 87476226
Landerneau=48.4536,-4.2565 87474239
Landivisiau=48.4960,-4.0822 87474270
Landrecies=50.1283,3.6820 87295642
Landry=45.5742,6.7338 87741777
Landébia=48.5074,-2.3314 87473264
Landévant=47.7596,-3.1251 87476234
Laneuveville-devant-Nancy=48.6556,6.2279 87141093
Langeac=45.1013,3.4907 87734319
Langeais=47.3241,0.4106 87571828
Langogne=44.7328,3.8573 87734350
Langon=44.5554,-0.2555 87582775
Langres=47.8769,5.3444 87142091
Lannemezan=43.1143,0.3874 87671123
Lannion=48.7276,-3.4604 87473223
Lantenay=47.3351,4.8610 87712323
Laon=49.5706,3.6244 87296012
Lapeyrouse=46.2268,2.8934 87641043
Laragne-Montéglin=44.3165,5.8190 87763755
Lardenne=43.5966,1.3839 87611939
Lardy=48.5206,2.2557 87545160
Laroche - Migennes=47.9610,3.5132 87683268
Laroque-Timbaut=44.2875,0.7497 87586412
Laroquebrou=44.9642,2.1929 87645135
Lathus-Saint-Rémy=46.3381,0.9650 87575498
Latour-de-Carol - Enveitg=42.4590,1.9045 87611483
Lauterbourg=48.9677,8.1827 87212464
Laval=48.0762,-0.7609 87478404
Laval-de-Cère=44.9512,1.9317 87594796
Lavaufranche=46.3213,2.2701 87597740
Lavaur=43.7035,1.8131 87615476
Lavilletertre=49.2025,1.9206 87381202
Lavoûte-sur-Loire=45.1215,3.9054 87734707
Le Blanc-Mesnil=48.9325,2.4775 87271478
Le Bosquet=43.5515,6.9817 87757757
Le Bourget=48.9310,2.4257 87271395
Le Bourget T11=48.9309,2.4257 87697359
Le Bouscat - Saint-Germaine=44.8709,-0.6140 87738096
Le Bousquet-d'Orb=43.6912,3.1689 87781583
Le Bras de Fer=48.6233,2.4506 87681395
Le Breuil-sur-Couze=45.4671,3.2621 87734228
Le Bruel=44.4813,3.3583 87783548
Le Buet=46.0188,6.9204 87746883
Le Bugue=44.9057,0.9428 87595744
Le Buisson-de-Cadouin=44.8472,0.9082 87595751
Le Burg=45.2158,1.4298 87594614
Le Cailar=43.6834,4.2354 87775825
Le Cateau-Cambrésis=50.0915,3.5400 87295220
Le Cellier=47.3135,-1.3507 87481168
Le Cendre - Orcet=45.7238,3.1887 87734160
Le Chambon-Feugerolles=45.3947,4.3224 87726711
Le Chénay Gagny=48.8771,2.5527 87113522
Le Coteau=46.0240,4.0862 87726828
Le Coudray-Montceaux=48.5662,2.4925 87681635
Le Creusot=46.8078,4.4304 87694000
Le Creusot - Montceau-les-Mines - Montchanin TGV=46.7653,4.4995 87694109
Le Croisic=47.2898,-2.5074 87481788
Le Dorat=46.2111,1.0793 87592543
Le Dramont=43.4178,6.8442 87757542
Le Fauga=43.4043,1.2827 87611046
Le Genest-Saint-Isle=48.0967,-0.8858 87478743
Le Grand Jardin=49.1506,0.2271 87444323
Le Grand-Lemps=45.3966,5.4231 87747220
Le Grau-du-Roi=43.5371,4.1403 87775866
Le Haut Banc=50.8163,1.7722 87316687
Le Havre=49.4930,0.1257 87413013
Le Lioran=45.0905,2.7533 87645473
Le Luc - Le Cannet=43.3902,6.3431 87755405
Le Mans=47.9957,0.1926 87396002
Le Mans Hôpital-Université=48.0149,0.1745 87743872
Le Meux - La Croix-Saint-Ouen=49.3594,2.7533 87276733
Le Molay-Littry=49.2493,-0.8810 87444083
Le Monastier-Pin-Moriès=44.5090,3.2521 87783308
Le Mée-sur-Seine=48.5401,2.6241 87682179
Le Méridien La Ferrière=45.7685,4.7484 87721522
Le Pallet=47.1438,-1.3469 87481424
Le Perray-en-Yvelines=48.6933,1.8561 87393298
Le Plessis Chenet=48.5736,2.4796 87681627
Le Plessis-Belleville=49.0959,2.7448 87271551
Le Poirier Université=50.3301,3.5027 87343210
Le Pont-de-Beauvoisin=45.5246,5.6808 87741470
Le Pont-de-Claix=45.1252,5.6999 87747519
Le Pouliguen=47.2825,-2.4331 87481762
Le Puy-en-Velay=45.0429,3.8924 87734699
Le Péage-de-Roussillon=45.3718,4.7954 87722678
Le Pénity=48.3646,-3.4764 87473553
Le Quesnoy=50.2502,3.6455 87295857
Le Raincy - Villemomble - Montfermeil=48.8893,2.5121 87113472
Le Rouget=44.8565,2.2355 87645192
Le Soler=42.6788,2.7931 87784512
Le Stade=48.9309,2.2606 87381095
Le Teich=44.6325,-1.0256 87582601
Le Theil - La Rouge=48.2673,0.6945 87396333
Le Theil-de-Bretagne=47.9187,-1.4320 87471342
Le Thor=43.9265,4.9963 87765453
Le Toec=43.5956,1.4014 87353573
Le Trayas=43.4747,6.9243 87757575
Le Tréport - Mers-les-Bains=50.0629,1.3764 87317529
Le Val d'Or=48.8565,2.2164 87382366
Le Verdon-sur-Mer=45.5492,-1.0651 87581389
Le Vernet d'Ariège=43.1894,1.6116 87611350
Le Vert de Maisons=48.7893,2.4315 87681247
Le Vieux Briollay=47.5740,-0.4829 87484139
Leforest=50.4278,3.0598 87345223
Lens=50.4268,2.8283 87345025
Lentilly=45.8216,4.6671 87721555
Lentilly Charpenay=45.8165,4.6824 87566919
Les Abrets - Fitilieu=45.5421,5.5755 87741496
Les Arcs - Draguignan=43.4555,6.4825 87755447
Les Ardoines=48.7829,2.4090 87492108
Les Aubrais=47.9268,1.9066 87543017
Les Bardys=45.9047,1.3774 87592048
Les Bons Pères=50.2799,4.0110 87297515
Les Bossons=45.9067,6.8392 87746768
Les Boullereaux Champigny=48.8249,2.5119 87113779
Les Cabannes=42.7863,1.6863 87611574
Les Cabrils=43.7797,3.1861 87781559
Les Cauquillous=43.7340,1.7547 87328021
Les Clairières de Verneuil=48.9922,1.9553 87386664
Les Coquetiers=48.8924,2.4994 87113845
Les Deux Jumeaux=43.3700,-1.7644 87677104
Les Essarts-le-Roi=48.7217,1.8904 87393280
Les Eyzies-de-Tayac-Sireuil=44.9412,1.0082 87595736
Les Flachères=45.7774,4.7542 87721704
Les Fontinettes=50.9408,1.8496 87317305
Les Grésillons=48.9201,2.3144 87272146
Les Houches=45.8936,6.7969 87746743
Les Lacs=48.1094,-1.3208 87471516
Les Laumes Alésia=47.5431,4.4626 87713115
Les Mais=48.4263,-3.3829 87473587
Les Martres-de-Veyre=45.6882,3.1932 87734178
Les Moussoux=45.9166,6.8590 87746818
Les Moutiers-en-Retz=47.0619,-2.0010 87481259
Les Mureaux=48.9928,1.9130 87386680
Les Noues=49.0323,2.4763 87276238
Les Ormes=46.9718,0.6079 87575118
Les Pavillons-sous-Bois=48.9024,2.5118 87113852
Les Perrières=47.0055,3.1467 87691600
Les Portes de Saint-Cyr=48.8062,2.0772 87710921
Les Praz de Chamonix=45.9395,6.8888 87746826
Les Pélerins=45.9126,6.8473 87746776
Les Quatre Roues=47.3326,1.7025 87576181
Les Quatre-Routes-du-Lot=44.9975,1.6439 87594564
Les Ramassiers=43.6025,1.3528 87353581
Les Rosiers-sur-Loire=47.3625,-0.2205 87487876
Les Sables Blancs=47.5752,-3.1320 87476267
Les Sables-d'Olonne=46.4999,-1.7811 87486449
Les Salelles=44.4833,3.2804 87783514
Les Saules=48.7455,2.4174 87546226
Les Tines=45.9506,6.8992 87746834
Les Trillers=46.4147,2.6001 87641373
Les Vallées=48.9134,2.2579 87386300
Les Versannes=45.0888,0.8575 87595702
Les Yvris Noisy-le-Grand=48.8232,2.5798 87113803
Les Échets=45.8747,4.9108 87723718
Les Églisottes-et-Chalaures=45.0942,-0.0438 87584532
Lesparre-Médoc=45.3035,-0.9454 87581314
Lesquin=50.5907,3.1177 87286849
Leucate La Franqui=42.9328,3.0129 87781088
Leval=50.1845,3.8367 87295790
Lexos=44.1424,1.8851 87613489
Lezennes=50.6206,3.0986 87287102
Lezoux=45.8212,3.3860 87734442
Liancourt - Rantigny=49.3247,2.4453 87276212
Liancourt-Saint-Pierre=49.2205,1.9055 87381210
Libercourt=50.4802,3.0087 87345256
Libourne=44.9159,-0.2363 87584052
Liesle=47.0588,5.8208 87718130
Lieusaint - Moissy=48.6283,2.5689 87682153
Ligugé=46.5203,0.3332 87575274
Lille CHR=50.6143,3.0343 87109306
Lille Europe=50.6392,3.0758 87223263
Lille Flandres=50.6366,3.0699 87286005
Lille Porte de Douai=50.6119,3.0758 87287250
Lillers=50.5616,2.4790 87342238
Limay=48.9841,1.7473 87381582
Limeray=47.4502,1.0500 87574335
Limersheim=48.4617,7.6604 87212274
Limoges Bénédictins=45.8361,1.2674 87592006
Limoges Montjovis=45.8384,1.2514 87592022
Limoux=43.0564,2.2228 87615161
Limoux Flassian=43.0685,2.2183 87598755
Lingolsheim=48.5594,7.6781 87214502
Lisieux=49.1383,0.2311 87444265
Lisière Pereire=48.9032,2.0733 87733683
Lisle-sur-Tarn=43.8564,1.8082 87615310
Lison=49.2268,-1.0503 87447219
Liverdun=48.7493,6.0617 87141069
Livron-sur-Drôme=44.7796,4.8305 87761247
Livry-sur-Seine=48.5105,2.6789 87682401
Lizy-sur-Ourcq=49.0219,3.0317 87116632
Liévin=50.4341,2.7716 87345041
Loches=47.1305,1.0005 87571471
Logelbach=48.0873,7.3206 87182345
Loison-sous-Lens=50.4402,2.8592 87345231
Loivre=49.3467,3.9907 87171728
Longages - Noé=43.3563,1.2520 87611053
Longecourt-en-Plaine=47.1938,5.1347 87712620
Longjumeau=48.7020,2.2944 87393611
Longpont=49.2727,3.2302 87271775
Longpré-les-Corps-Saints=50.0113,2.0028 87313122
Longroy - Gamaches=49.9819,1.5527 87313817
Longueau=49.8634,2.3521 87313049
Longueil-Annel=49.4672,2.8634 87272195
Longueil-Sainte-Marie=49.3425,2.7176 87276303
Longuerue - Vieux-Manoir=49.5567,1.2762 87411447
Longueville=48.5137,3.2498 87116137
Longueville-sur-Scie=49.7918,1.1103 87415141
Longuyon=49.4443,5.6045 87194274
Longwy=49.5130,5.7696 87194001
Lons-le-Saunier=46.6686,5.5511 87718239
Loos lez Lille=50.6128,3.0171 87286112
Loos-en-Gohelle=50.4379,2.7934 87345033
Loreux=47.3903,1.8345 87576157
Lorient Bretagne Sud=47.7556,-3.3662 87476002
Loriol-sur-Drôme=44.7545,4.8172 87761262
Lorraine TGV=48.9478,6.1698 87142109
Lothiers=46.6947,1.5630 87597104
Louhans=46.6309,5.2175 87713735
Loulay=46.0435,-0.5018 87491290
Lourches=50.3103,3.3434 87343475
Lourdes=43.1004,-0.0422 87671339
Louroux-de-Bouble=46.2241,2.9849 87641050
Louveciennes=48.8610,2.1230 87382457
Louvres=49.0497,2.5019 87276253
Louvroil=50.2683,3.9536 87295535
Lozanne=45.8541,4.6815 87721423
Luant=46.7358,1.5902 87597096
Luc=44.6541,3.8916 87734368
Luc-en-Diois=44.6137,5.4546 87761874
Luc-la-Primaube=44.2914,2.5545 87615773
Lucé=48.4367,1.4530 87394015
Ludon-Médoc=44.9744,-0.6118 87581181
Ludres=48.6220,6.1709 87141481
Lumes=49.7328,4.7834 87172189
Lunas=43.7096,3.1949 87781575
Lunel=43.6794,4.1311 87773408
Lunel-Viel=43.6812,4.0937 87773424
Lunery=46.9352,2.2750 87576280
Lunéville=48.5882,6.4973 87141150
Lurbe-Saint-Christau=43.1210,-0.6041 87672741
Lure=47.6833,6.4926 87185249
Lus-la-Croix-Haute=44.6710,5.6974 87747667
Lusignan=46.4355,0.1166 87485540
Lussac-les-Châteaux=46.4051,0.7187 87575845
Luttenbach-près-Munster=48.0353,7.1186 87182543
Lutzelbourg=48.7299,7.2517 87215160
Lutzelhouse=48.5181,7.2939 87214650
Luxeuil-les-Bains=47.8149,6.3727 87185595
Luxé=45.8874,0.1094 87583823
Luzarches=49.1172,2.4207 87276576
Luzenac - Garanou=42.7643,1.7531 87611558
Luzy=46.7941,3.9693 87696534
Luçon=46.4638,-1.1674 87486258
Lycée Henri Sellier=48.9165,2.5150 87988717
Lyon Gorge de Loup=45.7661,4.8046 87721175
Lyon Jean Macé=45.7450,4.8414 87282624
Lyon Part Dieu=45.7606,4.8594 87723197
Lyon Perrache=45.7485,4.8257 87722025
Lyon Saint-Exupéry TGV=45.7211,5.0750 87762906
Lyon Saint-Paul=45.7660,4.8271 87721159
Lyon Vaise=45.7799,4.8040 87721001
Lépin-le-Lac - La Bauche=45.5415,5.7650 87741439
Lérouville=48.7972,5.5387 87175240
Lézignan-Corbières=43.2000,2.7700 87615112
Macau=45.0041,-0.6200 87581199
Machecoul=46.9905,-1.8228 87481366
Machilly=46.2513,6.3282 87745588
Magalas=43.4676,3.2295 87781666
Magenta=48.8799,2.3584 87281873
Magland=46.0169,6.6215 87746412
Magnac - Vicq=45.6288,1.4438 87592279
Magnette=46.4641,2.6029 87641365
Magneux - Courlandon=49.3100,3.7331 87400986
Magny - Blandainville=48.3343,1.2811 87394429
Mailly-la-Ville=47.6042,3.6751 87683847
Maillé=47.0534,0.5830 87575068
Maintenon=48.5855,1.5921 87394130
Maison Blanche=49.2337,4.0225 87171272
Maisons-Alfort - Alfortville=48.8021,2.4270 87681155
Maisons-Laffitte=48.9456,2.1443 87386425
Maisse=48.3930,2.3931 87681486
Maizières-lès-Metz=49.2155,6.1589 87191106
Malansac=47.6756,-2.2962 87476689
Malaunay - Le Houlme=49.5133,1.0396 87411256
Malesherbes=48.2934,2.4012 87684415
Malling=49.4215,6.3022 87191627
Mamirolle=47.1999,6.1617 87718510
Mandelieu-la-Napoule=43.5239,6.9413 87757591
Manosque - Gréoux-les-Bains=43.8232,5.7933 87751321
Mantes Station=48.9837,1.7158 87381590
Mantes-la-Jolie=48.9898,1.7034 87381509
Marbache=48.8010,6.1092 87141796
Marcelcave=49.8532,2.5819 87313445
Marcheprime=44.6905,-0.8538 87582445
Marchezais - Broué=48.7685,1.5134 87393470
Mareil-Marly=48.8807,2.0791 87733667,87382812
Mareil-sur-Mauldre=48.8937,1.8715 87381715
Maresquel-Ecquemicourt=50.4078,1.9313 87317206
Mareuil-sur-Ourcq=49.1355,3.0757 87116665
Margaux=45.0358,-0.6854 87581215
Margival=49.4394,3.4027 87271882
Marienthal=48.7819,7.8232 87213603
Marignier=46.0888,6.5078 87746347
Marigny=46.1991,-0.4284 87485334
Marles-en-Brie=48.7340,2.8681 87116228
Marlieux - Châtillon=46.0639,5.0731 87723767
Marly-le-Roi=48.8713,2.0965 87382465
Marmagne=47.1002,2.2820 87576132
Marmagne sous Creusot=46.8335,4.3602 87694182
Marmande=44.5030,0.1680 87586545
Marne-la-Vallée Chessy=48.8699,2.7827 87111849
Maroeuil=50.3226,2.6983 87342188
Marolles-en-Hurepoix=48.5653,2.2903 87545186
Maromme=49.4799,1.0505 87411249
Marquillies=50.5477,2.8662 87342469
Marquise - Rinxent=50.8057,1.7299 87317339
Marquixanes=42.6428,2.4858 87784629
Marsac=46.0941,1.5856 87597625
Marsac-sur-L'isle=45.1861,0.6626 87595207
Marseillan Plage=43.3182,3.5355 87781294
Marseille Blancarde=43.2961,5.4066 87751081
Marseille Saint-Charles=43.3027,5.3804 87751008
Marseille-en-Beauvaisis=49.5709,1.9546 87313726
Marssac-sur-Tarn=43.9152,2.0269 87615419
Martigné-Ferchaud=47.8321,-1.3138 87471367
Martigues=43.3929,5.0258 87753509
Martres-Tolosane=43.1962,1.0168 87611087
Marvejols=44.5447,3.2811 87783282
Masseret=45.5362,1.5415 87594820
Massiac - Blesle=45.2538,3.1966 87734871
Massy - Palaiseau=48.7264,2.2575 87393579
Massy - Verrières=48.7343,2.2737 87383281
Massy Europe=48.7234,2.2719 87725465
Massy TGV=48.7258,2.2613 87393702
Massérac=47.6745,-1.9144 87471227
Matzenheim=48.3988,7.6196 87214130
Maubeuge=50.2730,3.9668 87295006
Maule=48.9092,1.8571 87381723
Maurecourt=48.9871,2.0596 87381483
Maurois=50.0675,3.4563 87345546
Maurs=44.7062,2.1996 87645168
Mauves-sur-Loire=47.2930,-1.3893 87481150
Mauzac-et-Grand-Castang=44.8558,0.7900 87584466
Mauzé-sur-le-Mignon=46.1996,-0.6737 87485250
Mayet=47.7601,0.2659 87396580
Mazamet=43.4978,2.3747 87615542
Mazingarbe=50.4609,2.7005 87342121
Meaux=48.9578,2.8740 87116103
Mehun-sur-Yèvre=47.1394,2.2071 87576116
Melun=48.5277,2.6554 87682005
Menars=47.6450,1.4056 87574244
Mende=44.5223,3.5020 87783605
Mennecy=48.5709,2.4332 87681411
Mennessis=49.6916,3.2711 87296434
Mennetou-sur-Cher=47.2689,1.8765 87576728
Menton=43.7744,7.4933 87756486
Menton Garavan=43.7852,7.5173 87756494
Mer=47.7059,1.5064 87574194
Mertzwiller=48.8720,7.6782 87213207
Mervans=46.7989,5.1794 87713701
Merxheim=47.9126,7.3023 87182725
Messac - Guipry=47.8222,-1.8182 87471185
Messein=48.6129,6.1378 87141499
Mesves - Bulcy=47.2421,3.0065 87696187
Mesvres=46.8628,4.2450 87694158
Metz=49.1095,6.1766 87192039
Metz Nord=49.1367,6.1679 87192070
Metzeral=48.0133,7.0733 87182816
Meudon=48.8148,2.2411 87393108
Meudon Val Fleury=48.8080,2.2409 87393082
Meulan - Hardricourt=49.0056,1.9021 87381830
Meung-sur-Loire=47.8299,1.6919 87574137
Meurchin=50.4971,2.8931 87345272
Meursault=46.9690,4.7954 87713560
Meuse TGV=48.9785,5.2710 87147322
Meximieux - Pérouges=45.9016,5.1935 87723585
Meymac=45.5302,2.1641 87594275
Meyrargues=43.6440,5.5396 87751370
Mignaloux - Nouaillé=46.5261,0.4117 87575704
Milhaud=43.7885,4.3033 87775098
Millas=42.6889,2.6938 87784546
Millau=44.1023,3.0746 87783001
Milly-sur-Thérain=49.5035,1.9882 87313700
Miniac-Morvan=48.5315,-1.9148 87478131
Mionnay=45.8967,4.9198 87723726
Miramas=43.5807,5.0003 87753004
Miraumont=50.0959,2.7345 87342030
Miribel=45.8221,4.9539 87723528
Mitry - Claye=48.9757,2.6425 87271528
Modane=45.1934,6.6582 87742007
Mohon=49.7526,4.7331 87172155
Moirans=45.3222,5.5819 87747329
Moirans La Galifette=45.3242,5.5652 87747691
Moissac=44.1024,1.0773 87611889
Molsheim=48.5371,7.5004 87214577
Mommenheim=48.7562,7.6422 87212142
Monestier-de-Clermont=44.9120,5.6340 87747592
Monistrol-d'Allier=44.9697,3.6500 87734335
Monnaie=47.4987,0.7933 87574681
Monnerville=48.3485,2.0321 87545111
Monsempron-Libos=44.4866,0.9412 87586453
Mont de Terre=50.6177,3.0966 87287128
Mont-Dauphin - Guillestre=44.6746,6.6156 87763508
Mont-Louis - La Cabanasse=42.5021,2.1131 87784793
Mont-de-Marsan=43.8849,-0.5047 87671016
Mont-sur-Meurthe=48.5599,6.4496 87141143
Montaigu=46.9837,-1.3162 87481465
Montaigut-le-Blanc=46.1367,1.7340 87597674
Montargis=48.0069,2.7428 87684001
Montastruc-la-Conseillère=43.7160,1.5979 87615369
Montataire=49.2510,2.4362 87276618
Montauban Ville Bourbon=44.0144,1.3415 87611244
Montauban-de-Bretagne=48.1902,-2.0527 87471086
Montaudran=43.5735,1.4804 87612010
Montaut Bétharram=43.1270,-0.1983 87672113
Montbard=47.6187,4.3362 87713131
Montbarrey=47.0360,5.6366 87718866
Montbartier=43.9242,1.2645 87611699
Montbazon=47.2917,0.7215 87571406
Montbizot=48.1515,0.1909 87396044
Montbrison=45.6045,4.0783 87726448
Montbéliard=47.5105,6.8014 87184523
Montceau-les-Mines=46.6707,4.3610 87694620
Montchanin=46.7593,4.4815 87694307
Montdidier=49.6415,2.5630 87313346
Monte-Carlo Country Club=43.7544,7.4482 87338590
Montendre=45.2805,-0.3962 87491183
Montereau=48.3799,2.9430 87682302
Montescourt-Lizerolles=49.7381,3.2520 87296418
Monteux=44.0375,4.9948 87765818
Montfavet=43.9326,4.8739 87765412
Montferrand - Thoraise=47.1847,5.9075 87718106
Montfort-l'Amaury - Méré=48.8022,1.8154 87393892
Montfort-le-Gesnois=48.0406,0.4064 87396291
Montfort-sur-Meu=48.1389,-1.9491 87471078
Montgeron - Crosne=48.7081,2.4622 87682104
Montgeroult - Courcelles=49.0806,2.0035 87381160
Monthermé=49.8656,4.7405 87172056
Montigny - Beauchamp=49.0076,2.1977 87276089
Montigny-en-Ostrevent=50.3615,3.1883 87345306
Montigny-sur-Loing=48.3366,2.7386 87684100
Montlaur=43.4752,1.5776 87618207
Montlouis-sur-Loire=47.3915,0.8174 87571273
Montluel=45.8478,5.0575 87723569
Montluçon=46.3381,2.5962 87641001
Montluçon Rimard=46.3356,2.6115 87323675
Montmoreau=45.3983,0.1380 87583674
Montmorillon=46.4175,0.8737 87575480
Montmédy=49.5229,5.3717 87194209
Montmélian=45.5031,6.0433 87741181
Montoir-de-Bretagne=47.3210,-2.1617 87481713
Montpaon=43.8685,3.1097 87781534
Montpellier Saint-Roch=43.6047,3.8807 87773002
Montpellier Sud de France=43.5948,3.9246 87688887
Montpon-Ménestérol=45.0063,0.1593 87595322
Montrabé=43.6450,1.5240 87611848
Montreuil=48.8067,2.1512 87382879
Montreuil sur Mer=50.4662,1.7692 87317164
Montreuil-Bellay=47.1254,-0.1483 87487637
Montreuil-sur-Ille=48.3073,-1.6742 87478032
Montreuil-sur-Thérain=49.3815,2.2003 87316406
Montreux-Vieux=47.6179,7.0254 87184275
Montrichard=47.3438,1.1718 87574855
Montroc le Planet=45.9964,6.9345 87746867
Montrond-les-Bains=45.6444,4.2488 87726885
Montry - Condé=48.8908,2.8262 87116400
Montréjeau - Gourdan-Polignan=43.0781,0.5735 87611152
Monts=47.2818,0.6545 87575035
Montsoult - Maffliers=49.0661,2.3223 87276493
Montsûrs=48.1415,-0.5506 87478537
Montville=49.5513,1.0700 87411801
Montélimar=44.5591,4.7448 87764001
Montérolier - Buchy=49.6032,1.3347 87411454
Monéteau - Gurgy=47.8508,3.5798 87683557
Moosch=47.8607,7.0508 87182592
Morannes=47.7391,-0.4180 87484170
Morbier=46.5392,6.0176 87715433
Morcenx=44.0336,-0.9086 87673103
Moret - Veneux-les-Sablons=48.3784,2.7994 87682278
Moreuil=49.7770,2.4758 87313320
Morez=46.5262,6.0236 87715441
Morgny-la-Pommeraye=49.5232,1.2479 87411439
Morhange=48.9366,6.6590 87192286
Morières-lès-Avignon=43.9415,4.9082 87765420
Morlaix=48.5780,-3.8325 87474338
Mormant=48.6136,2.8888 87116087
Morre=47.2259,6.0673 87391300
Mortcerf=48.7892,2.9076 87116244
Morteau=47.0537,6.6047 87718619
Morvillars=47.5495,6.9351 87184424
Mothern=48.9347,8.1616 87212456
Motteville=49.6366,0.8498 87411280
Mouans-Sartoux=43.6203,6.9741 87401323
Mouchard=46.9769,5.7996 87718833
Moulin Galant=48.5863,2.4733 87681403
Moulins sur Allier=46.5613,3.3388 87696328
Moulis - Listrac=45.0840,-0.7447 87581231
Moult - Argences=49.1112,-0.1864 87444190
Mourmelon-le-Petit=49.1313,4.3181 87174409
Mouroux=48.8140,3.0423 87116285
Moustéru=48.5075,-3.2435 87473512
Mouy - Bury=49.3205,2.3264 87313577
Moyeuvre-Grande=49.2467,6.0432 87191718
Moûtiers - Salins - Brides-les-Bains=45.4863,6.5314 87741728
Muhlbach-sur-Munster=48.0246,7.0876 87182733
Muizon=49.2781,3.8915 87171298
Mulhouse=47.7422,7.3424 87182063
Mulhouse Dornach=47.7471,7.3085 87182055
Mulhouse Musées=47.7514,7.2948 87534339
Mulhouse Zu Rhein Tram-Train=47.7436,7.3170 87472639
Mullerhof=48.5245,7.3120 87214643
Munchhausen=48.9238,8.1410 87212449
Mundolsheim=48.6448,7.7214 87212100
Munster=48.0383,7.1342 87182394
Munster Badischhof=48.0391,7.1529 87386540
Murat=45.1091,2.8696 87645481
Muret=43.4648,1.3244 87611038
Mussidan=45.0343,0.3541 87595298
Musée d'Orsay=48.8608,2.3257 87547307
Mutzig=48.5338,7.4622 87214585
Mâcon=46.3026,4.8249 87725689
Mâcon Loché TGV=46.2829,4.7789 87725705
Mâlain=47.3270,4.8105 87713065
Ménil Flin=48.5050,6.6592 87141390
Mérens-les-Vals=42.6595,1.8371 87611525
Mérenvielle=43.6365,1.1503 87611814
Méricourt - Ribemont=49.9556,2.5726 87313064
Mériel=49.0778,2.2053 87276675
Mérignac Arlac=44.8266,-0.6261 87278259
Méroux=47.5866,6.8990 87184408
Méru=49.2323,2.1325 87313668
Méry-sur-Oise=49.0577,2.1907 87276667
Mézidon-Canon=49.0710,-0.0750 87444208
Mézériat=46.2351,5.0466 87725838
Naintré=46.7595,0.4963 87575175
Najac=44.2218,1.9762 87613463
Namps - Quevauvillers=49.8082,2.1053 87313379
Nancy=48.6899,6.1746 87141002
Nangis=48.5613,3.0126 87116095
Nanterre La Folie=48.8974,2.2244 87386011
Nanterre Université=48.9012,2.2158 87386318
Nantes=47.2161,-1.5424 87481002
Nanteuil - Saâcy=48.9738,3.2200 87116558
Nanteuil-le-Haudouin=49.1427,2.7946 87271577
Nantiat=46.0056,1.1564 87592444
Nançois - Tronville=48.7180,5.2912 87175067
Narbonne=43.1904,3.0059 87781104
Naucelle=44.1855,2.3635 87615732
Neau=48.1575,-0.4767 87478545
Nemours - Saint-Pierre=48.2679,2.6858 87684126
Nerpuy=46.7834,0.5257 87575167
Nesle=49.7639,2.9090 87313486
Neufchâteau=48.3583,5.6904 87141291
Neufchâtel-Hardelot=50.6236,1.6431 87317099
Neuilly - Porte Maillot=48.8780,2.2845 87381020
Neuilly Porte Maillot RER E=48.8782,2.2832 87731448
Neuillé-Pont-Pierre=47.5580,0.5649 87571547
Neussargues=45.1253,2.9792 87645507
Neuves-Maisons=48.6148,6.1079 87141507
Neuvic=45.1000,0.4450 87595272
Neuville Université=49.0143,2.0789 87334482
Neuville-sur-Sarthe=48.0706,0.1997 87396028
Neuvy-Pailloux=46.8836,1.8642 87597070
Nevers=46.9873,3.1507 87696005
Nevers Le Banlay=47.0069,3.1637 87559070
Nexon=45.6916,1.1784 87592725
Nice=43.7046,7.2619 87756056
Nice Pont Michel=43.7218,7.2914 87590299
Nice Riquier=43.7056,7.2902 87756353
Nice Saint-Augustin=43.6707,7.2162 87756254
Niederbronn-les-Bains=48.9524,7.6341 87213256
Nieppe=50.6967,2.8290 87287151
Nieul=45.9274,1.1724 87592410
Niolon=43.3402,5.2569 87753582
Niort=46.3195,-0.4546 87485300
Niversac=45.1383,0.8082 87595512
Nogent - Le Perreux=48.8388,2.4943 87113746
Nogent-l'Artaud - Charly=48.9689,3.3221 87116566
Nogent-le-Rotrou=48.3256,0.8103 87394296
Nogent-sur-Seine=48.4978,3.4937 87118190
Nogent-sur-Vernisson=47.8528,2.7376 87684274
Nointel - Mours=49.1327,2.2807 87276758
Noisy-le-Roi=48.8415,2.0618 87393876,87733659
Noisy-le-Sec=48.8963,2.4593 87113217
Noizay=47.4097,0.8959 87574368
Nomain=50.5024,3.2063 87286609
Nonancourt=48.7757,1.1929 87393553
Nort-sur-Erdre=47.4419,-1.5034 87481598
Nortkerque=50.8830,2.0232 87287292
Notre-Dame de Briançon=45.5393,6.4688 87741694
Notre-Dame-d'Oé=47.4596,0.7070 87574699
Nouan-le-Fuzelier=47.5338,2.0331 87543157
Nouvion-sur-Meuse=49.6973,4.7950 87172213
Nouzonville=49.8120,4.7428 87172023
Novillars=47.2840,6.1327 87718411
Novéant-sur-Moselle=49.0286,6.0521 87192427
Noyal - Acigné=48.1188,-1.5278 87471540
Noyelles-sur-Mer=50.1875,1.7046 87317396
Noyen-sur-Sarthe=47.8745,-0.0982 87396374
Noyon=49.5774,3.0064 87276782
Nozières - Brignon=43.9760,4.2073 87775353
Nuits sous Ravières=47.7291,4.2112 87713156
Nuits-Saint-Georges=47.1305,4.9562 87713529
Nurieux-Volognat=46.1842,5.5327 87743351
Négrondes=45.3460,0.8612 87595132
Nérondes=46.9997,2.8222 87576454
Nézel - Aulnay=48.9388,1.8405 87381731
Nîmes=43.8323,4.3658 87775007
Nîmes Pont du Gard=43.8168,4.5077 87703975
Nœux-les-Mines=50.4830,2.6739 87342139
Obermodern-Zutzendorf=48.8426,7.5470 87213165
Obernai=48.4622,7.4888 87214288
Objat=45.2647,1.4068 87594630
Oderen=47.9119,6.9735 87182634
Oermingen=49.0004,7.1317 87215632
Ogeu-les-Bains=43.1539,-0.5076 87672709
Oissel=49.3431,1.1018 87411207
Olette - Canaveilles=42.5547,2.2719 87784728
Ollioules - Sanary-sur-Mer=43.1226,5.8250 87755231
Olonne-sur-Mer=46.5487,-1.7674 87486431
Oloron-Sainte-Marie=43.1948,-0.6123 87672725
Ondres=43.5686,-1.4572 87673319
Onville=49.0137,5.9791 87192435
Onzain - Chaumont-sur-Loire=47.4920,1.1860 87574319
Orange=44.1373,4.8196 87765107
Orangis Bois de l'Épine=48.6363,2.4077 87681346
Orchamps=47.1501,5.6591 87718361
Orchies=50.4770,3.2489 87286583
Orgerus - Béhoust=48.8268,1.7028 87393447
Orgon=43.7859,5.0457 87753707
Orly Ville=48.7418,2.4026 87546200
Orléans=47.9080,1.9047 87543009
Ormoy-Villers=49.2003,2.8380 87271585
Orry-la-Ville - Coye=49.1390,2.4900 87276279
Ors=50.1032,3.6268 87295667
Orthez=43.4842,-0.7678 87672253
Osny=49.0628,2.0577 87381145
Ossès - Saint-Martin-d'Arrossa=43.2352,-1.3049 87673707
Ostricourt=50.4454,3.0324 87345249
Oudon=47.3434,-1.2920 87481184
Ouges=47.2559,5.0728 87712604
Oullins=45.7166,4.8136 87722207
Ourscamp=49.5341,2.9540 87276774
Oyonnax=46.2597,5.6533 87743534
Ozoir-la-Ferrière=48.7707,2.6898 87116020
Pagny-le-Château=47.0462,5.2011 87713669
Pagny-sur-Meuse=48.6965,5.7336 87175828
Pagny-sur-Moselle=48.9852,6.0250 87192468
Paimpol=48.7769,-3.0461 87473868
Pamiers=43.1162,1.6195 87611343
Pamproux=46.3996,-0.0519 87485524
Pantin=48.8981,2.4007 87113209
Paray-le-Monial=46.4473,4.1137 87694687
Parc des Expositions=48.9733,2.5138 87271486
Parempuyre=44.9447,-0.6193 87581710
Parent - Coudes - Champeix=45.6140,3.2178 87734194
Paris Austerlitz=48.8423,2.3649 87547026,87547000
Paris Bercy Bourgogne - Pays d'Auvergne=48.8392,2.3828 87686667
Paris Est=48.8767,2.3584 87113001
Paris Gare de Lyon=48.8449,2.3735 87686006,87686030
Paris Gare du Nord=48.8802,2.3552 87271031,87271023,87271007
Paris Montparnasse=48.8412,2.3205 87391102,87391011,87391003
Paris Saint-Lazare=48.8762,2.3253 87384008
Parsac - Gouzon=46.1986,2.1744 87597724
Pas des Lanciers=43.4097,5.2538 87753285
Pau=43.2918,-0.3696 87672006
Pauillac=45.2038,-0.7551 87581256
Paulhaguet=45.2102,3.5004 87734293
Pavilly=49.5639,0.9506 87411272
Peille=43.7920,7.3800 87756791
Peillon Sainte-Thècle=43.7678,7.3668 87756783
Peltre=49.0739,6.2220 87192203
Penhoët=47.2907,-2.2009 87321745
Penne-d'Agenais=44.3800,0.8030 87586438
Penthièvre=47.5580,-3.1331 87476424
Pernes - Camblain=50.4802,2.4311 87342550
Perpignan=42.6963,2.8798 87784009
Perrignier=46.3033,6.4249 87745620
Pers=44.8870,2.2404 87645176
Persan - Beaumont=49.1480,2.2791 87276469
Pertuis=43.6846,5.5037 87751362
Pessac=44.8046,-0.6319 87581751
Pessac Alouette=44.7934,-0.6596 87581793
Petit Jouy - Les Loges=48.7709,2.1470 87393504
Petit Vaux=48.6759,2.3340 87393652
Petit-Croix=47.6101,6.9947 87184267
Peyrehorade=43.5468,-1.1158 87672337
Peyrilhac - Saint-Jouvent=45.9596,1.1700 87592428
Pezou=47.8673,1.1409 87574541
Phalempin=50.5154,3.0199 87286500
Pibrac=43.6214,1.2892 87611830
Picon Busserine=43.3310,5.3927 87759290
Picquigny=49.9462,2.1433 87313106
Pierre-Buffière=45.6995,1.3473 87592253
Pierre-Bénite=45.7067,4.8245 87722231
Pierrefitte - Stains=48.9641,2.3721 87271163
Pierrefitte - Stains T11=48.9599,2.3681 87697326
Pierrelatte=44.3747,4.7038 87764308
Pierrelaye=49.0196,2.1537 87276097
Pignans=43.2985,6.2248 87755389
Pihen-lès-Guînes=50.8728,1.7846 87316679
Pins-Justaret=43.4792,1.3996 87618116
Plaisir - Grignon=48.8317,1.9433 87393421
Plaisir - Les Clayes=48.8305,1.9601 87393629
Plancoët=48.5217,-2.2289 87473272
Plerguer=48.5315,-1.8506 87478123
Plestan=48.4256,-2.4425 87473090
Pleudihen-sur-Rance=48.4994,-1.9618 87478149
Pleyber-Christ=48.5078,-3.8826 87474320
Plouaret Trégor=48.6063,-3.4668 87473181
Plougonver=48.4584,-3.3705 87473538
Plouharnel - Carnac=47.6043,-3.1184 87476416
Plouigneau=48.5647,-3.7101 87474411
Plounérin=48.5816,-3.5682 87473199
Plouvara - Plerneuf=48.5086,-2.8925 87473132
Pléchâtel=47.8720,-1.7764 87471177
Plénée-Jugon=48.3767,-2.3546 87473082
Podensac=44.6490,-0.3589 87582734
Pointe de Grave=45.5671,-1.0659 87581397
Poissy=48.9329,2.0414 87386573
Poitiers=46.5823,0.3332 87575001
Poix-Terron=49.6500,4.6365 87172171
Poix-de-Picardie=49.7779,1.9898 87313395
Poligny=46.8443,5.7001 87718189
Poliénas=45.2560,5.4736 87761742
Polliat=46.2446,5.1238 87725846
Pomas=43.1124,2.2892 87615146
Pompey=48.7730,6.1306 87141788
Pons=45.5781,-0.5389 87491100
Pont Cardinet=48.8875,2.3142 87381111
Pont Petit=49.0600,2.1305 87276154
Pont d'Ardres=50.8921,1.9712 87281410
Pont de Bois=50.6240,3.1303 87286831
Pont de Briques=50.6828,1.6268 87317115
Pont de Dore=45.8428,3.4903 87734459
Pont de Lignon=45.2598,4.1372 87726786
Pont de Rungis Aéroport d'Orly=48.7482,2.3728 87546192
Pont de Sallaumines=50.4158,2.8632 87345124
Pont de l'Alma=48.8626,2.3010 87393041
Pont de la Deûle=50.3981,3.0850 87345207
Pont du Garigliano - Hôpital Européen Georges Pompidou=48.8395,2.2712 87393322
Pont-Melvez=48.4702,-3.3114 87473520
Pont-Remy=50.0472,1.8988 87313130
Pont-Saint-Esprit=44.2535,4.6433 87764555
Pont-Saint-Vincent=48.6024,6.1032 87141523
Pont-Sainte-Maxence=49.3097,2.6029 87276329
Pont-d'Ain=46.0540,5.3343 87743120
Pont-de-Buis=48.2544,-4.0861 87474056
Pont-de-Veyle=46.2679,4.8930 87725804
Pont-de-l'Arche=49.3171,1.1597 87415661
Pont-du-Château=45.7886,3.2378 87734087
Pont-l'Évêque=49.2870,0.1922 87444349
Pont-sur-Yonne=48.2863,3.2015 87683136
Pont-à-Mousson=48.9006,6.0508 87141820
Pont-à-Vendin=50.4714,2.8752 87345264
Pontanevaux=46.2130,4.7729 87725721
Pontarlier=46.9009,6.3535 87715003
Pontchaillou=48.1192,-1.6911 87471391
Pontcharra - Saint-Forgeux=45.8715,4.4928 87721464
Pontcharra sur Bréda=45.4342,6.0079 87747493
Pontchâteau=47.4354,-2.0882 87481846
Pontgouin=48.4779,1.1414 87394247
Ponthierry - Pringy=48.5349,2.5446 87682526
Pontmort=45.9395,3.1601 87734103
Pontoise=49.0471,2.0955 87276139
Pontorson - Mont-Saint-Michel=48.5527,-1.5049 87478263
Pontrieux=48.7056,-3.1574 87473843
Pontrieux Halte=48.6980,-3.1645 87473835
Porchefontaine=48.7969,2.1540 87393165
Pornic=47.1146,-2.0976 87481283
Pornichet=47.2705,-2.3446 87481747
Port Boulet=47.2488,0.1556 87571794
Port-Brillet=48.1107,-0.9741 87478750
Port-Saint-Père - Saint-Mars=47.1165,-1.7393 87481218
Port-Sainte-Marie=44.2504,0.3905 87586107
Port-Vendres=42.5136,3.1026 87784264
Port-de-Bouc=43.4071,4.9846 87753459
Port-de-Piles=47.0103,0.5989 87575076
Port-la-Nouvelle=43.0199,3.0388 87781062
Porte de Clichy=48.8940,2.3146 87111278
Portet Saint-Simon=43.5279,1.3892 87611400
Portets=44.6930,-0.4254 87582718
Porté-Puymorens=42.5391,1.8248 87611509
Pougny - Chancy=46.1447,5.9614 87745380
Pougues-les-Eaux=47.0768,3.0940 87696211
Pouilly-sur-Loire=47.2822,2.9661 87696179
Pouxeux=48.1039,6.5810 87144428
Pouzauges=46.7524,-0.8147 87487314
Prades - Molitg-les-Bains=42.6171,2.4294 87784637
Preignac=44.5783,-0.3022 87582767
Presles Courcelles=49.1135,2.2876 87276501
Prin-Deyrançon=46.2190,-0.6365 87485268
Pringy=45.9395,6.1233 87746206
Prissé-la-Charrière=46.1528,-0.4936 87485359
Prouvy - Thiant=50.3168,3.4611 87343418
Provenchères-sur-Fave=48.3046,7.0855 87144345
Provins=48.5558,3.3028 87116160
Prunay=49.1988,4.1836 87171629
Pruniers-en-Sologne=47.3132,1.6722 87576199
Précy-sur-Oise=49.2033,2.3765 87276410
Puget-Ville=43.2831,6.1384 87755363
Puteaux=48.8835,2.2335 87382382
Puybrun=44.9216,1.7842 87594754
Puyoô=43.5245,-0.9108 87672279
Péreire - Levallois=48.8854,2.2979 87381012
Pérenchies=50.6670,2.9773 87286278
Périgueux=45.1874,0.7079 87595009
Questembert=47.6832,-2.4496 87476671
Quiberon=47.4853,-3.1182 87476457
Quimper=47.9945,-4.0921 87474098
Quimperlé=47.8694,-3.5527 87476317
Quincieux=45.9069,4.7786 87721290
Quédillac=48.2485,-2.1452 87473058
Rabastens - Coufouleux=43.8198,1.7306 87615328
Raedersheim=47.8869,7.2840 87182717
Raismes=50.3902,3.4788 87343319
Rambouillet=48.6438,1.8315 87393314
Ranchot=47.1526,5.7247 87718338
Rang-du-Fliers - Verton - Berck=50.4158,1.6481 87317057
Ranguin=43.5692,6.9693 87757732
Ranspach=47.8816,7.0127 87182402
Raon-l'Étape=48.4040,6.8373 87144626
Rassuen=43.4967,4.9731 87753426
Razac-sur-l'Isle=45.1659,0.5993 87595223
Recquignies=50.2840,4.0445 87295022
Redon=47.6520,-2.0878 87471300
Reichshoffen=48.9311,7.6581 87213249
Reignac-sur-Indre=47.2178,0.9013 87571455
Reignier-Ésery=46.1256,6.2675 87746511
Reims=49.2590,4.0244 87171009
Remiremont=48.0164,6.5989 87144451
Remise à Jorelle=48.8932,2.4878 87988709
Remy=49.4331,2.7059 87313403
Renescure=50.7320,2.3714 87281451
Rennes=48.1035,-1.6727 87471003
Rethel=49.5044,4.3696 87172270
Retiers=47.9133,-1.3898 87471359
Retournac=45.2013,4.0361 87734749
Reuilly=47.0854,2.0475 87597039
Revigny-sur-Ornain=48.8240,4.9856 87175018
Revin=49.9388,4.6425 87172080
Rezé Pont Rousseau=47.1932,-1.5495 87481036
Ria-Sirach=42.6034,2.3907 87784660
Ribécourt-Dreslincourt=49.5063,2.9271 87276766
Riedseltz=48.9911,7.9630 87213462
Rieux - Angicourt=49.2987,2.5214 87276352
Rilly-la-Montagne=49.1665,4.0409 87171595
Riom - Châtel-Guyon=45.8900,3.1205 87734053
Ris-Orangis=48.6594,2.4144 87681338
Rivarennes=47.2677,0.3619 87571653
Rive-de-Gier=45.5243,4.6066 87726331
Rives=45.3575,5.4919 87747246
Rivesaltes=42.7664,2.8679 87784173
Rixheim=47.7490,7.4064 87182071
Roanne=46.0394,4.0632 87726802
Rocamadour - Padirac=44.8184,1.6573 87613042
Roche-lez-Beaupré=47.2763,6.1110 87718403
Rochefort=45.9472,-0.9636 87485144
Rochy-Condé=49.3986,2.1727 87313601
Rodez=44.3626,2.5806 87613422
Roeschwoog=48.8335,8.0299 87212407
Rognac=43.4866,5.2307 87753251
Roissy-en-Brie=48.7955,2.6502 87116038
Romans - Bourg-de-Péage=45.0489,5.0498 87761650
Romanèche-Thorins=46.1764,4.7421 87725739
Rombas - Clouange=49.2561,6.0991 87191734
Romilly-la-Puthenaye=49.0039,0.8549 87387175
Romilly-sur-Seine=48.5144,3.7289 87118158
Romorantin-Lanthenay=47.3554,1.7390 87576025
Ronchamp=47.6990,6.6233 87185314
Ronchin=50.6046,3.0784 87286534
Roppenheim=48.8511,8.0623 87212415
Roquebrune-Cap-Martin=43.7606,7.4573 87756460
Roquesérière - Buzet=43.7512,1.6199 87615351
Rosa Parks=48.8960,2.3740 87654798
Rosheim=48.5052,7.4909 87214320
Rosières-aux-Salines=48.6056,6.3505 87141127
Rosières-en-Santerre=49.8225,2.7114 87313460
Rosny Bois Perrier=48.8826,2.4810 87113696
Rosny-sous-Bois=48.8710,2.4856 87113704
Rosny-sur-Seine=48.9973,1.6301 87415885
Rosporden=47.9603,-3.8328 87474155
Rosult=50.4564,3.3490 87286567
Rothau=48.4590,7.2075 87214726
Roubaix=50.6956,3.1635 87286732
Rouen Rive Droite=49.4488,1.0941 87411017
Rouffach=47.9602,7.3125 87182337
Rougemont Chanteloup=48.9309,2.5150 87431791
Rouillé=46.4190,0.0422 87485532
Rountzenheim=48.8204,8.0119 87212373
Royan=45.6259,-1.0167 87491803
Royat - Chamalières=45.7676,3.0615 87734038
Rue=50.2731,1.6757 87317404
Ruffec=46.0305,0.1902 87583849
Ruffey-lès-Echirey=47.3706,5.0794 87713826
Rully=46.8804,4.7610 87712026
Rumilly=45.8630,5.9479 87746149
Ruminghem=50.8621,2.1577 87287300
Rungis La Fraternelle=48.7403,2.3530 87546291
Russ Hersbach=48.4982,7.2519 87214684
Réaumont - Saint-Cassien=45.3688,5.5347 87747279
Réding=48.7430,7.0959 87215079
Régny=45.9877,4.2151 87721050
Rémilly=49.0140,6.3951 87192237
Rœux=50.3034,2.8950 87342089
Saales=48.3472,7.1104 87214783
Sablé-sur-Sarthe=47.8416,-0.3419 87396408
Saillagouse=42.4569,2.0321 87784835
Saillans=44.6944,5.1940 87761817
Saillat - Chassenon=45.8696,0.8117 87592717
Sain-Bel=45.8111,4.6012 87721605
Saincaize-Meauce=46.9314,3.0719 87696260
Sains-du-Nord=50.0889,4.0017 87295709
Saint-Agnan=46.5020,3.8788 87694851
Saint-Agne=43.5797,1.4502 87611301
Saint-Aignan - Noyers=47.2869,1.3838 87574897
Saint-Aigulin - La Roche-Chalais=45.1573,-0.0190 87584540
Saint-Amand-Longpré=47.6931,1.0120 87574640
Saint-Amand-Montrond - Orval=46.7265,2.4859 87576322
Saint-Amand-les-Eaux=50.4433,3.4195 87343103
Saint-Amarin=47.8729,7.0287 87182600
Saint-Amour=46.4338,5.3342 87718296
Saint-André-de-Corcy=45.9259,4.9488 87723734
Saint-André-de-Cubzac=44.9913,-0.4405 87491241
Saint-André-le-Gaz=45.5445,5.5242 87723494
Saint-André-lez-Lille=50.6545,3.0476 87286195
Saint-Antoine=43.3696,5.3578 87751826
Saint-Antoine-de-Breuilh=44.8467,0.1520 87584201
Saint-Antoine-du-Rocher=47.5038,0.6165 87571539
Saint-Armel=48.0144,-1.5949 87471318
Saint-Astier=45.1390,0.5228 87595249
Saint-Aubin - Saint-Luperce=48.4476,1.3318 87394213
Saint-Aubin-sur-Scie=49.8717,1.0667 87415125
Saint-Aulaire=45.2488,1.3987 87594622
Saint-Aunès=43.6354,3.9629 87773465
Saint-Avold=49.0859,6.7206 87193318
Saint-Avre - La Chambre=45.3531,6.3028 87741306
Saint-Ay=47.8631,1.7500 87574129
Saint-Blaise-la-Roche Poutay=48.4076,7.1653 87214742
Saint-Bonnet-de-Rochefort=46.1484,3.1394 87641076
Saint-Brice-sur-Vienne=45.8781,0.9523 87592691
Saint-Brieuc=48.5076,-2.7650 87473009
Saint-Béron - La Bridoire=45.5039,5.7319 87741454
Saint-Chamas=43.5512,5.0403 87753202
Saint-Chamond=45.4726,4.5169 87726307
Saint-Christophe-Vallon=44.4646,2.4078 87613257
Saint-Chély-d'Apcher=44.8017,3.2707 87783241
Saint-Chéron=48.5512,2.1256 87545509
Saint-Clair - Les Roches=45.4504,4.7697 87722652
Saint-Claude=46.3900,5.8603 87743633
Saint-Cloud=48.8454,2.2169 87382358
Saint-Clément - Laronxe=48.5312,6.6081 87141374
Saint-Cyprien=44.8633,1.0435 87595777
Saint-Cyprien Arènes=43.5934,1.4180 87446179
Saint-Cyr Les Lecques - La Cadière=43.1855,5.7039 87755215
Saint-Cyr-en-Val La Source=47.8192,1.9476 87543116
Saint-Cyr-l'École=48.7991,2.0734 87393223
Saint-Césaire=43.8134,4.3276 87775072
Saint-Dalmas de Tende=44.0558,7.5835 87756866
Saint-Denis=48.9355,2.3460 87271015
Saint-Denis-de-Pile=44.9786,-0.1981 87584508
Saint-Denis-des-Murs=45.7889,1.5514 87592097
Saint-Denis-lès-Martel=44.9459,1.6663 87594572
Saint-Dizier=48.6424,4.9479 87175000
Saint-Dié-des-Vosges=48.2822,6.9487 87144014
Saint-Erme-Outre-et-Ramecourt=49.5270,3.8577 87171751
Saint-Fargeau-Ponthierry=48.5645,2.5425 87682542
Saint-Florent-sur-Cher=46.9922,2.2526 87576272
Saint-Florentin - Vergigny=47.9811,3.7310 87683318
Saint-Flour - Chaudes-Aigues=45.0350,3.1063 87783175
Saint-Fons=45.7058,4.8526 87728501
Saint-Féliu-d'Avall=42.6773,2.7378 87784520
Saint-Gaudens=43.1050,0.7291 87611137
Saint-Geniès-de-Malgoirès=43.9502,4.2149 87775361
Saint-Genouph=47.3710,0.5970 87571851
Saint-Georges-d'Aurac=45.1605,3.4947 87734301
Saint-Georges-de-Commiers=45.0438,5.7018 87747568
Saint-Georges-de-Luzençon=44.0666,2.9838 87783423
Saint-Georges-de-Reneins=46.0622,4.7189 87721340
Saint-Geours-de-Maremne=43.6714,-1.2413 87673269
Saint-Germain-au-Mont-d'Or=45.8884,4.8043 87721282
Saint-Germain-des-Fossés=46.2092,3.4306 87732206
Saint-Germain-du-Puy=47.0965,2.4846 87576405
Saint-Germain-les-Belles=45.6099,1.4800 87592287
Saint-Germain-sur-Ille=48.2395,-1.6542 87478016
Saint-Gervais-les-Bains Le Fayet=45.9064,6.7013 87744078,87746479
Saint-Gildas-des-Bois=47.5166,-2.0439 87476762
Saint-Gilles Lycée Haut-Rhin=48.0759,7.2610 87181552
Saint-Gilles-Croix-de-Vie=46.6965,-1.9413 87486571
Saint-Gratien=48.9640,2.2853 87276170
Saint-Hilaire - Brizambourg=45.8501,-0.5347 87491324
Saint-Hilaire - Saint-Nazaire=45.0713,5.2439 87761684
Saint-Hilaire-de-Chaléons=47.1058,-1.8651 87481234
Saint-Hilaire-de-Riez=46.7167,-1.9497 87486563
Saint-Hilaire-sur-Helpe=50.1320,3.9140 87297531
Saint-Jacques-de-la-Lande=48.0671,-1.7142 87471052
Saint-Jean-Pied-de-Port=43.1679,-1.2380 87673723
Saint-Jean-d'Angély=45.9408,-0.5098 87491357
Saint-Jean-de-Losne=47.0997,5.2441 87713651
Saint-Jean-de-Luz - Ciboure=43.3858,-1.6612 87677120
Saint-Jean-de-Maurienne Arvan=45.2775,6.3547 87742320
Saint-Jean-de-Verges=43.0129,1.6081 87611624
Saint-Jodard=45.8857,4.1252 87726851
Saint-Jory=43.7384,1.3716 87611657
Saint-Joseph le Castellas=43.3519,5.3771 87759316
Saint-Julien - Clénay=47.4060,5.1282 87713834
Saint-Julien-du-Sault=48.0269,3.3027 87683227
Saint-Julien-en-Genevois=46.1420,6.0855 87745430
Saint-Junien=45.8814,0.9005 87592709
Saint-Just-en-Chaussée=49.5036,2.4295 87313270
Saint-Laurent - Gainneville=49.5286,0.2523 87413310
Saint-Laurent-d'Aigouze=43.6393,4.1931 87775841
Saint-Laurent-de-la-Prée - Fouras=45.9930,-1.0274 87485136
Saint-Laurent-du-Var=43.6625,7.1944 87756346
Saint-Laurent-en-Grandvaux=46.5748,5.9512 87715417
Saint-Leu-d'Esserent=49.2141,2.4178 87276402
Saint-Leu-la-Forêt=49.0157,2.2426 87276600
Saint-Lothain=46.8232,5.6440 87718197
Saint-Loubès=44.9224,-0.4333 87584730
Saint-Louis=47.5906,7.5560 87182139
Saint-Louis La Chaussée=47.6095,7.5312 87181016
Saint-Léger-sur-Dheune=46.8485,4.6286 87694364
Saint-Léon-sur-l'Isle=45.1233,0.4923 87595264
Saint-Léonard-de-Noblat=45.8320,1.4817 87592071
Saint-Lô=49.1170,-1.0995 87447003
Saint-Macaire=44.5686,-0.2271 87582825
Saint-Maixent-L'École=46.4066,-0.2011 87485490
Saint-Malo=48.6469,-2.0042 87478107
Saint-Mammès=48.3822,2.8159 87682294
Saint-Marcel=43.2882,5.4671 87751701
Saint-Marcel en Dombes=45.9504,4.9775 87723742
Saint-Marcellin=45.1509,5.3236 87761718
Saint-Mariens - Saint-Yzan=45.1391,-0.3918 87491209
Saint-Mars-la-Brière=48.0285,0.3657 87396283
Saint-Martin d'Étampes=48.4275,2.1454 87545350
Saint-Martin du Touch=43.5998,1.3719 87353599
Saint-Martin-d'Oney=43.9301,-0.6517 87671495
Saint-Martin-de-Crau=43.6223,4.8003 87753681
Saint-Martin-du-Mont=46.0959,5.3030 87743112
Saint-Martin-le-Beau=47.3552,0.9058 87574459
Saint-Martory=43.1386,0.9349 87611103
Saint-Mathurin-sur-Loire=47.4122,-0.3182 87487892
Saint-Maurice-de-Beynost=45.8274,4.9770 87723536
Saint-Michel - Valloire=45.2169,6.4719 87742361
Saint-Michel Notre-Dame=48.8535,2.3455 87547315
Saint-Michel-sur-Meurthe=48.3270,6.8883 87144683
Saint-Michel-sur-Orge=48.6355,2.3066 87545202
Saint-Médard-d'Eyrans=44.7169,-0.5057 87582692
Saint-Médard-de-Guizières=45.0156,-0.0488 87584607
Saint-Médard-sur-Ille=48.2742,-1.6675 87478024
Saint-Nabord=48.0462,6.5819 87146217
Saint-Nazaire=47.2864,-2.2111 87481705
Saint-Nom-la-Bretèche Forêt de Marly=48.8678,2.0509 87382481
Saint-Nom-la-Bretèche Forêt de Marly T13=48.8679,2.0509 87733071
Saint-Omer=50.7536,2.2668 87281444
Saint-Omer-en-Chaussée=49.5306,1.9971 87313718
Saint-Ouen=48.9053,2.3226 87271247
Saint-Ouen-l'Aumône=49.0453,2.1065 87276105
Saint-Ouen-l'Aumône Liesse=49.0339,2.1279 87337980
Saint-Ouen-l'Aumône Quartier de l'Église=49.0400,2.1037 87381426
Saint-Paterne-Racan=47.6042,0.4783 87571554
Saint-Patrice=47.2855,0.3097 87571810
Saint-Paul-de-Varax=46.1000,5.1282 87723783
Saint-Piat=48.5430,1.5905 87394148
Saint-Pierre-Quiberon=47.5211,-3.1389 87476440
Saint-Pierre-d'Albigny=45.5574,6.1562 87741223
Saint-Pierre-d'Aurillac=44.5752,-0.1876 87582833
Saint-Pierre-de-Chignac=45.1235,0.8561 87595520
Saint-Pierre-des-Corps=47.3861,0.7236 87571240
Saint-Pierre-en-Faucigny=46.0593,6.3758 87746313
Saint-Pierre-la-Cour=48.1136,-1.0253 87478768
Saint-Pierre-le-Moûtier=46.7932,3.1117 87696294
Saint-Pierre-sur-Dives=49.0231,-0.0406 87444216
Saint-Pol-sur-Ternoise=50.3791,2.3394 87342337
Saint-Priest=45.6867,4.9342 87723353
Saint-Priest-Taurion=45.8872,1.4002 87592055
Saint-Pé-de-Bigorre=43.1016,-0.1620 87671362
Saint-Péray=44.9477,4.8503 87761494
Saint-Quentin=49.8400,3.2970 87296004
Saint-Quentin en Yvelines - Montigny-le-Bretonneux=48.7866,2.0452 87393843
Saint-Quentin-Fallavier=45.6381,5.0999 87723387
Saint-Rambert-d'Albon=45.2978,4.8108 87761106
Saint-Rambert-en-Bugey=45.9473,5.4386 87743740
Saint-Raphaël Valescure=43.4236,6.7691 87757526
Saint-Remy-en-l'Eau=49.4682,2.4259 87313288
Saint-Roch=49.8934,2.2837 87313080
Saint-Romain-de-Popey=45.8616,4.5423 87721456
Saint-Romain-le-Puy=45.5546,4.1208 87726430
Saint-Rome-de-Cernon=44.0140,2.9674 87783431
Saint-Saturnin-lès-Avignon=43.9532,4.9353 87765438
Saint-Savinien=45.8759,-0.6779 87491035
Saint-Saviol=46.1470,0.2179 87575365
Saint-Senoux - Pléchâtel=47.8978,-1.7662 87471169
Saint-Seurin-sur-l'Isle=45.0114,-0.0027 87584615
Saint-Sulpice (Tarn)=43.7751,1.6807 87615344
Saint-Sulpice - Auteuil=49.3474,2.1164 87313684
Saint-Sulpice - Izon=44.9143,-0.3921 87584722
Saint-Sulpice-Laurière=46.0469,1.4762 87592345
Saint-Symphorien-de-Marmagne=46.8442,4.3378 87694174
Saint-Sébastien=46.3860,1.5467 87592493
Saint-Sébastien Frêne Rond=47.1904,-1.4957 87354597
Saint-Sébastien Pas Enchantés=47.2070,-1.5109 87354589
Saint-Thégonnec=48.4942,-3.9483 87474312
Saint-Vallier sur Rhône=45.1864,4.8144 87761130
Saint-Victor - Thizy=46.0025,4.2810 87721043
Saint-Victor-l'Abbaye=49.6770,1.1097 87415166
Saint-Victurnien=45.8766,1.0096 87592683
Saint-Vincent le Château=45.1489,3.9186 87734715
Saint-Vincent-de-Tyrosse=43.6577,-1.3065 87673277
Saint-Vit=47.1835,5.8091 87718320
Saint-Yrieix-la-Perche=45.5193,1.2054 87592824
Saint-Égrève Saint-Robert=45.2357,5.6713 87747352
Saint-Émilion=44.8812,-0.1592 87584102
Saint-Étienne Bellevue=45.4171,4.3927 87726190
Saint-Étienne Carnot=45.4470,4.3853 87726901
Saint-Étienne Châteaucreux=45.4434,4.3997 87726000
Saint-Étienne La Terrasse=45.4648,4.3796 87726158
Saint-Étienne Le Clapier=45.4371,4.3782 87726174
Saint-Étienne-de-Montluc=47.2747,-1.7857 87481812
Saint-Étienne-du-Rouvray=49.3772,1.1096 87411215
Sainte-Anne=47.6786,-2.9605 87476648
Sainte-Bazeille=44.5327,0.0931 87586479
Sainte-Colombe=46.8792,6.2660 87715151
Sainte-Colombe Septveilles=48.5296,3.2560 87116178
Sainte-Cécile-d'Andorge=44.2554,3.9758 87775239
Sainte-Eulalie - Carbon-Blanc=44.8978,-0.4940 87491282
Sainte-Foy-la-Grande=44.8369,0.2215 87584193
Sainte-Gauburge=48.7173,0.4281 87444604
Sainte-Geneviève-des-Bois=48.6532,2.3132 87545210
Sainte-Lizaigne=47.0023,2.0298 87597054
Sainte-Marthe en Provence=43.3392,5.3904 87751842
Sainte-Maure - Noyant=47.1112,0.5769 87575050
Sainte-Pazanne=47.1055,-1.8139 87481226
Saintes=45.7487,-0.6179 87491001
Salbris=47.4252,2.0478 87543165
Sallanches - Combloux - Megève=45.9357,6.6364 87746438
Sallaumines=50.4223,2.8557 87345215
Salles-Courbatiès=44.4752,2.0788 87613877
Salomé=50.5415,2.8366 87342451
Salon-de-Provence=43.6391,5.0886 87753764
Salses-le-Château=42.8356,2.9174 87784157
Sannois=48.9702,2.2638 87276188
Sanry-sur-Nied=49.0446,6.3400 87192229
Santenay les Bains=46.9107,4.7018 87713594
Santes=50.5920,2.9620 87286401
Santeuil - Le Perchay=49.1242,1.9489 87381186
Sarcelles - Saint-Brice=48.9953,2.3687 87276386
Sarlat-la-Canéda=44.8770,1.2203 87595827
Sarliève - Cournon=45.7388,3.1681 87734152
Sarrance=43.0496,-0.6000 87672766
Sarre-Union=48.9360,7.0850 87215459
Sarrebourg=48.7381,7.0529 87215012
Sarreguemines=49.1073,7.0686 87193615
Sartrouville=48.9380,2.1575 87386417
Sathonay - Rillieux=45.8203,4.8753 87723700
Saubusse=43.6603,-1.1902 87673251
Saujon=45.6665,-0.9300 87491811
Saulon=47.2240,5.1046 87713628
Saumur=47.2690,-0.0714 87487603
Sausset-les-Pins=43.3329,5.1100 87753558
Sauveterre-la-Lémance=44.5894,1.0115 87586495
Savenay=47.3586,-1.9510 87481838
Savennières - Béhuard=47.3817,-0.6540 87484329
Saverdun=43.2394,1.5706 87611368
Saverne=48.7445,7.3621 87212225
Savigny-le-Temple - Nandy=48.5955,2.5837 87682187
Savigny-sur-Orge=48.6761,2.3517 87545236
Savonnières=47.3606,0.5442 87571844
Savy-Berlette=50.3539,2.5577 87342253
Saône=47.2098,6.1013 87718502
Sceaux - Boëssé=48.1221,0.5724 87396317
Scherwiller=48.2869,7.4302 87214205
Schirmeck - La Broque=48.4797,7.2159 87214692
Schweighouse-sur-Moder=48.8287,7.7426 87213108
Schwindratzheim=48.7536,7.6005 87212159
Seclin=50.5486,3.0350 87286518
Sedan=49.6950,4.9304 87172254
Selles-Saint-Denis=47.3884,1.9222 87576140
Selles-sur-Cher=47.2817,1.5462 87576868
Seltz=48.8966,8.0987 87212431
Sennecey-le-Grand=46.6406,4.8743 87725614
Senozan=46.3921,4.8711 87725671
Sens=48.1979,3.2678 87683003
Sept-Saulx=49.1511,4.2570 87171645
Septèmes-les-Vallons=43.4031,5.3702 87751800
Sermaise=48.5354,2.0686 87545517
Sermizelles - Vézelay=47.5289,3.7929 87683722
Serqueux=49.6315,1.5395 87411470
Serquigny=49.1074,0.7190 87444315
Serres=44.4247,5.7184 87763722
Servas - Lent=46.1307,5.1681 87723791
Servon-sur-Vilaine=48.1122,-1.4668 87471532
Servoz=45.9245,6.7634 87746719
Sessenheim=48.7965,7.9893 87212365
Seugy=49.1190,2.3989 87272039
Seurre=46.9964,5.1513 87713677
Sevran - Livry=48.9360,2.5348 87271429
Sevran Beaudottes=48.9474,2.5247 87271445
Seyssel - Corbonod=45.9630,5.8315 87745828
Sierck-les-Bains=49.4437,6.3503 87191635
Sierentz=47.6560,7.4591 87182105
Sillé-le-Guillaume=48.1819,-0.1290 87396234
Simandre-sur-Suran=46.2202,5.4211 87743336
Simiane-Collongue=43.4347,5.4261 87751438
Sin-le-Noble=50.3566,3.1128 87345405
Siorac-en-Périgord=44.8197,0.9845 87595769
Sisteron=44.1902,5.9466 87751206
Soissons=49.3692,3.3381 87271817
Solignac - Le Vigen=45.7562,1.2857 87592246
Solliès-Pont=43.1908,6.0464 87755330
Somain=50.3557,3.2774 87345314
Sommery=49.6297,1.4354 87411462
Sorgues - Châteauneuf-du-Pape=44.0054,4.8756 87765206
Sospel=43.8765,7.4538 87756825
Sotteville-lès-Rouen=49.4129,1.1024 87411223
Souillac=44.9021,1.4666 87594333
Soulac-sur-Mer=45.5082,-1.1176 87581371
Soultz-sous-Forêts=48.9348,7.8827 87213421
Souppes - Château-Landon=48.1819,2.7350 87684217
Sous le Bois=50.2656,3.9396 87295543
Stade de France Saint-Denis=48.9178,2.3513 87164780
Staffelfelden=47.8280,7.2652 87182691
Stains La Cerisaie T11=48.9548,2.3921 87697334
Steenbecque=50.6807,2.5101 87342295
Steenwerck=50.7135,2.7856 87286161
Steinbourg=48.7635,7.4163 87212209
Stephansfeld=48.7176,7.7046 87212126
Strasbourg=48.5850,7.7346 87212027
Strasbourg Roethig=48.5633,7.6950 87212191
Strazeele=50.7135,2.6312 87286203
Sucé-sur-Erdre=47.3431,-1.5300 87590828
Surdon=48.6648,0.1344 87444562
Suresnes Mont Valérien=48.8715,2.2213 87382374
Surgères=46.1132,-0.7623 87485227
Survilliers - Fosses=49.0996,2.5253 87276261
Sury-le-Comtal=45.5291,4.1825 87726422
Suèvres=47.6802,1.4541 87574236
Sète=43.4125,3.6966 87773200
Sèvres - Ville-d'Avray=48.8275,2.2005 87382341
Sèvres Rive Gauche=48.8214,2.2148 87393124
Sées=48.5999,0.1662 87444695
Sélestat=48.2601,7.4433 87214056
Sénas=43.7410,5.0734 87753715
Sérifontaine=49.3573,1.7640 87381269
Sérézin-du-Rhône=45.6272,4.8181 87722546
Sévérac=47.5499,-2.0727 87476754
Sévérac-d'Aveyron=44.3247,3.0569 87783365
Tacoignières - Richebourg=48.8296,1.6690 87393454
Taconnaz=45.8992,6.8259 87746750
Tain-l'Hermitage - Tournon=45.0722,4.8400 87761163
Talence Médoquine=44.8165,-0.6006 87748350
Tanus=44.1003,2.3151 87615674
Tarare=45.8899,4.4392 87721472
Tarascon=43.8013,4.6572 87765354
Tarascon-sur-Ariège=42.8495,1.5999 87611590
Tarbes=43.2400,0.0694 87671008
Tassin=45.7615,4.7586 87721514
Taverny=49.0254,2.2219 87276634
Teillé=48.1812,0.1913 87396051
Templeuve=50.5286,3.1756 87286625
Tenay - Hauteville=45.9222,5.5016 87743757
Tende=44.0899,7.5942 87756882
Tergnier=49.6592,3.2972 87296442
Terrasson-Lavilledieu=45.1358,1.3004 87594408
Tessonnières=43.9284,1.9370 87615245
Teting-sur-Nied=49.0516,6.6646 87193342
Thann=47.8088,7.1070 87182568
Thann Centre=47.8099,7.1010 87472605
Thann Saint-Jacques=47.8133,7.0938 87182881
Thaon=48.2447,6.4164 87144097
Theillay=47.3140,2.0444 87543199
Thenissey=47.4948,4.6222 87713099
Thenon=45.1602,1.0687 87595579
Thiaville-sur-Meurthe=48.4140,6.8103 87141432
Thiennes=50.6524,2.4729 87342287
Thiers=45.8611,3.5432 87734475
Thieux - Nantouillet=49.0084,2.6805 87272054
Thionville=49.3539,6.1695 87191007
Thiviers=45.4190,0.9213 87595124
Thomery=48.3945,2.7640 87682252
Thonon-les-Bains=46.3690,6.4817 87745646
Thouars=46.9852,-0.2098 87487009
Thouaré-sur-Loire=47.2651,-1.4410 87481143
Thourotte=49.4761,2.8830 87276741
Thun le Paradis=49.0069,1.9192 87381822
Thuès Carença=42.5229,2.2227 87784751
Théoule-sur-Mer=43.5135,6.9368 87757583
Thésée=47.3223,1.3121 87328195
Thézy-Glimont=49.8119,2.4359 87316125
Tieffenbach - Struth=48.9062,7.2553 87215699
Tiercé=47.6175,-0.4693 87484147
Tincques=50.3570,2.4980 87342303
Tonnay-Charente=45.9434,-0.8979 87485151
Tonneins=44.3928,0.3141 87586651
Tonnerre=47.8594,3.9735 87713198
Torfou-Sèvremoine=47.0331,-1.1174 87486894
Torpes - Boussières=47.1638,5.8888 87718114
Toul=48.6790,5.8806 87141044
Toulon=43.1284,5.9293 87755009
Toulon Sainte-Musse=43.1251,5.9728 87742262
Toulouse Matabiau=43.6112,1.4536 87611004
Tourcoing=50.7168,3.1680 87286542
Tournan-en-Brie=48.7393,2.7596 87116210
Tournay=43.1836,0.2390 87671172
Tournemire - Roquefort=43.9698,3.0166 87783456
Tournus=46.5667,4.9066 87725622
Tours=47.3898,0.6937 87571000
Tourville-la-Rivière=49.3248,1.0990 87411181
Toury=48.1936,1.9396 87543074
Touët-de-l'Escarène=43.8471,7.3644 87756817
Tracy - Sancerre=47.3376,2.8804 87696161
Traou Nez=48.7486,-3.1350 87322347
Trappes=48.7751,2.0066 87393835
Tricot=49.5620,2.5816 87313353
Trie-Château=49.2827,1.8180 87381236
Triel-sur-Seine=48.9810,2.0058 87381806
Trilport=48.9601,2.9495 87116491
Trith-Saint-Léger=50.3318,3.4893 87343400
Trois Chênes=47.6481,6.8462 87184242
Tronsanges=47.1130,3.0542 87696203
Trouville - Deauville=49.3600,0.0842 87444372
Troyes=48.2961,4.0653 87118000
Trégonneau - Squiffiec=48.6244,-3.1743 87473819
Trélazé=47.4527,-0.4696 87701532
Trémolat=44.8625,0.8303 87584474
Tulle=45.2587,1.7565 87594499
Tullins Fures=45.3010,5.4922 87761759
Turckheim=48.0856,7.2795 87182352
Turenne=45.0380,1.6007 87594556
Uchaud=43.7584,4.2683 87775106
Uckange=49.3033,6.1568 87191130
Urmatt=48.5258,7.3385 87214635
Urt=43.4994,-1.3006 87672386
Urçay - La Perche=46.6295,2.5866 87576348
Us=49.0997,1.9708 87381178
Ussel=45.5574,2.3143 87594093
Ustaritz Jatxou=43.4048,-1.4490 87673624
Uzerche=45.4407,1.5703 87594200
Vaas=47.6708,0.3165 87396598
Vaires - Torcy=48.8750,2.6400 87116293
Val d'Argenteuil=48.9504,2.2309 87381798
Val de Fontenay=48.8542,2.4891 87113712
Val-de-Reuil=49.2754,1.2241 87415877
Val-de-Vesle=49.1779,4.2222 87171611
Valdahon=47.1497,6.3423 87718544
Valdahon Camp Militaire=47.1510,6.3149 87718601
Valence=44.9280,4.8933 87761007
Valence TGV Rhône-Alpes Sud=44.9915,4.9787 87763029
Valence d'Agen=44.1117,0.8916 87611863
Valenciennes=50.3633,3.5171 87343004
Valençay=47.1632,1.5584 87576215
Valergues - Lansargues=43.6727,4.0601 87773432
Valleiry=46.1093,5.9673 87745414
Valleroy - Moineville=49.2057,5.9360 87192732
Vallon-en-Sully=46.5363,2.6108 87641357
Vallorcine=46.0325,6.9327 87746875
Valmondois=49.0918,2.2024 87276535
Valognes=49.5055,-1.4799 87447284
Vandières=48.9522,6.0392 87192476
Vannes=47.6652,-2.7525 87476606
Vanves - Malakoff=48.8182,2.2921 87391532
Varades - Saint-Florent le Vieil=47.3744,-1.0197 87484386
Varangéville - Saint-Nicolas=48.6353,6.3129 87141101
Varennes-sur-Allier=46.3155,3.3942 87696351
Varennes-sur-Fouzon=47.2144,1.6145 87576231
Varetz=45.1912,1.4473 87594606
Varilhes=43.0416,1.6285 87611327
Vauboyen=48.7591,2.1921 87393538
Vaucelles=49.0219,2.2288 87276626
Vaucresson=48.8369,2.1526 87382267
Vaudagne=45.9089,6.7727 87746727
Vaumoise=49.2339,2.9886 87271601
Vauvert=43.6950,4.2702 87775817
Vaux-sur-Seine=49.0070,1.9634 87381814
Vauxaillon=49.4741,3.4096 87297283
Vauzelles=47.0014,3.1342 87691469
Vayrac=44.9501,1.7063 87594739
Vayres=44.8972,-0.3169 87584714
Veauche - Saint-Galmier=45.5659,4.2934 87726208
Veigné=47.2915,0.7349 87571414
Velars-sur-Ouche=47.3265,4.9275 87712331
Vendenheim=48.6660,7.7178 87212118
Vendeuvre-sur-Barse=48.2401,4.4672 87118257
Vendôme=47.8021,1.0679 87574558
Vendôme - Villiers-sur-Loir TGV=47.8219,1.0211 87571216
Venerque - Vernet=43.4334,1.4261 87611392
Verdun=49.1654,5.3797 87175778
Vergèze - Codognan=43.7399,4.2188 87775114
Vermenton=47.6606,3.7320 87683664
Vern-sur-Seiche=48.0470,-1.5967 87471029
Vernaison=45.6456,4.8133 87722264
Verneuil-l'Étang=48.6447,2.8250 87116079
Verneuil-sur-Avre=48.7425,0.9292 87393595
Vernon - Giverny=49.0913,1.4786 87415604
Vernou-la-Celle-sur-Seine=48.3865,2.8425 87682468
Vernouillet - Verneuil=48.9812,1.9829 87386656
Verrey-sous-Salmaise=47.4386,4.6700 87713081
Versailles Chantiers=48.7958,2.1359 87393009
Versailles Château Rive Gauche=48.8004,2.1288 87393157
Versailles Rive Droite=48.8097,2.1348 87382861
Versigny=49.6574,3.4336 87296608
Vert Galant=48.9447,2.5667 87271437
Vertaizon=45.7845,3.2883 87734426
Vertou=47.1861,-1.4780 87481408
Verzeille=43.1305,2.3213 87615138
Vesoul=47.6178,6.1519 87185009
Veuves - Monteaux=47.4757,1.1239 87574327
Veynes Dévoluy=44.5320,5.8158 87763300
Viaduc Sainte-Marie=45.8971,6.7850 87746735
Viarmes=49.1169,2.3684 87276568
Vias=43.3157,3.4254 87781260
Vic - Mireval=43.5008,3.7995 87773531
Vic-le-Comte=45.6649,3.2071 87734186
Vic-sur-Cère=44.9759,2.6317 87645440
Vichy=46.1270,3.4304 87732008
Vidauban=43.4309,6.4339 87755421
Vieilleville=46.0911,1.6736 87597633
Vielmur-sur-Agout=43.6239,2.0896 87615492
Vienne=45.5212,4.8742 87722587
Vierzon=47.2265,2.0598 87576009
Vierzon Forges=47.2100,2.0995 87576090
Vierzy=49.2910,3.2773 87271783
Vieux-Thann=47.8059,7.1195 87182550
Vieux-Thann Zone Industrielle=47.8021,7.1326 87181289
Vif=45.0477,5.6855 87747576
Vigeois=45.3829,1.5149 87594218
Vigneux-sur-Seine=48.7082,2.4145 87681304
Vignory=48.2701,5.1242 87142232
Villabé=48.5926,2.4616 87681619
Villaines-sous-Bois=49.0798,2.3514 87272021
Villars-les-Dombes=46.0042,5.0284 87723759
Villedieu-les-Poêles=48.8340,-1.2256 87447698
Villefort=44.4395,3.9240 87775197
Villefranche - Vernet-les-Bains=42.5920,2.3704 87784686
Villefranche-de-Lauragais=43.3985,1.7147 87615013
Villefranche-de-Rouergue=44.3475,2.0365 87613893
Villefranche-du-Périgord=44.6270,1.0491 87595892
Villefranche-sur-Cher=47.2948,1.7681 87576884
Villefranche-sur-Mer=43.7071,7.3141 87756361
Villefranche-sur-Saône=45.9845,4.7208 87721332
Villefranque=43.4314,-1.4565 87673616
Villeherviers=47.3694,1.7973 87576165
Villenave-d'Ornon=44.7683,-0.5473 87581835
Villeneuve Triage=48.7452,2.4382 87681809
Villeneuve-Loubet=43.6299,7.1341 87756304
Villeneuve-Saint-Georges=48.7301,2.4460 87681825
Villeneuve-la-Comtesse=46.0987,-0.5131 87491258
Villeneuve-la-Guyard=48.3424,3.0717 87683102
Villeneuve-le-Roi=48.7399,2.4261 87545277
Villeneuve-lès-Maguelone=43.5438,3.8499 87773515
Villeneuve-sur-Allier=46.6592,3.2470 87696310
Villeneuve-sur-Yonne=48.0850,3.2869 87683219
Villennes-sur-Seine=48.9395,1.9993 87386649
Villenouvelle=43.4330,1.6611 87618215
Villeparisis - Mitry-le-Neuf=48.9532,2.6024 87271510
Villeperdue=47.2020,0.6336 87575043
Villepinte=48.9629,2.5120 87271452
Villepreux - Les Clayes=48.8239,1.9931 87393413
Villereversure=46.1944,5.3977 87743328
Villers-Bretonneux=49.8629,2.5214 87313437
Villers-Cotterêts=49.2503,3.0937 87271734
Villers-Saint-Paul=49.2826,2.4899 87276378
Villers-Saint-Sépulcre=49.3681,2.2204 87313593
Villers-sur-Mer=49.3160,0.0099 87444398
Villetaneuse Université=48.9600,2.3425 87697318
Villiers - Neauphle - Pontchartrain=48.8155,1.8769 87393884
Villiers Montbarbin=48.8633,2.8830 87116749
Villiers-le-Bel - Gonesse - Arnouville=48.9942,2.4162 87276220
Villiers-sur-Marne - Le Plessis-Trévise=48.8230,2.5418 87113795
Vimy=50.3732,2.8230 87342576
Vinay=45.2080,5.4101 87761726
Vincelles=47.7042,3.6285 87683631
Vincey=48.3436,6.3355 87144063
Vinça=42.6481,2.5276 87784611
Vions - Chanaz=45.8243,5.8072 87741108
Vire=48.8463,-0.8829 87448159
Vireux-Molhain=50.0828,4.7234 87172114
Virieu sur Bourbre=45.4917,5.4721 87747204
Virieu-le-Grand - Belley=45.8483,5.6536 87741504
Viroflay Rive Droite=48.8057,2.1683 87382887
Viroflay Rive Gauche=48.8005,2.1711 87393215
Viry-Châtillon=48.6762,2.3864 87681312
Viry-Noureuil=49.6274,3.2504 87297051
Vis à Marles=50.5050,2.5171 87342535
Vitrolles Aéroport Marseille Provence=43.4417,5.2371 87439554
Vitry-en-Artois=50.3276,2.9821 87342113
Vitry-le-François=48.7181,4.5876 87174276
Vitry-sur-Seine=48.8008,2.4022 87545293
Vitré=48.1227,-1.2118 87471508
Vittel=48.2025,5.9419 87144279
Viviers-du-Lac=45.6485,5.9033 87741140
Viviez - Decazeville=44.5556,2.2183 87613661
Vivoin - Beaumont=48.2302,0.1448 87396077
Vivonne=46.4266,0.2653 87575290
Viévola=44.1126,7.5628 87756890
Voiron=45.3640,5.5951 87747287
Voivres-lès-le-Mans=47.9304,0.0853 87396358
Volvic=45.8647,3.0031 87641423
Vonnas=46.2273,4.9917 87725820
Voreppe=45.2904,5.6321 87747337
Vorey=45.1829,3.9114 87734723
Vosves=48.5151,2.5991 87682500
Vougeot - Gilly-lès-Cîteaux=47.1756,4.9716 87713511
Voujeaucourt=47.4790,6.7700 87184531
Voutré=48.1341,-0.2922 87478560
Voves=48.2750,1.6223 87545707
Vrigne-Meuse=49.7011,4.8438 87172221
Vulaines-sur-Seine - Samoreau=48.4305,2.7531 87682443
Vélines=44.8520,0.1037 87584177
Vénissieux=45.7056,4.8881 87723320
Véretz - Montlouis=47.3715,0.8199 87574434
Wacquemoulin=49.5033,2.6117 87316208
Walbach=48.0580,7.2335 87182360
Walbourg=48.8862,7.8093 87213405
Walheim=47.6416,7.2633 87181065
Waligator Parc=49.2249,6.1595 87191098
Wallers=50.3846,3.3937 87343301
Wambaix=50.1339,3.3114 87345595
Watten - Éperlecques=50.8254,2.2080 87281436
Wattignies - Templemars=50.5793,3.0520 87286526
Wavrin=50.5744,2.9367 87286419
Wesserling=47.8900,6.9975 87182618
Weyersheim=48.7178,7.7971 87213678
Wihr-au-Val - Soultzbach=48.0461,7.2095 87182378
Willer-sur-Thur=47.8425,7.0693 87182584
Wilwisheim=48.7458,7.5078 87212175
Wimille - Wimereux=50.7638,1.6137 87317123
Wingen-sur-Moder=48.9201,7.3811 87213744
Wisches=48.5076,7.2701 87214676
Wissembourg=49.0319,7.9501 87213470
Woippy=49.1488,6.1556 87192088
Xertigny=48.0530,6.3768 87144121
Ychoux=44.3293,-0.9460 87582536
Yerres=48.7068,2.4834 87682112
Yffiniac=48.4702,-2.6525 87473116
Ygos-Saint-Saturnin=43.9782,-0.7362 87671487
Ytrac=44.9107,2.3644 87645101
Yvetot=49.6220,0.7501 87413385
Zillisheim=47.6943,7.2945 87182196
Èze=43.7222,7.3568 87756387
Échirolles=45.1530,5.7189 87725895
École-Valentin=47.2750,5.9945 87710731
Écommoy=47.8246,0.2692 87396564
Écouen - Ézanville=49.0227,2.3632 87276394
Égletons=45.4024,2.0651 87594168
Égly=48.5824,2.2221 87545475
Éguzon-Chantôme=46.4398,1.5522 87597153
Éloyes=48.0871,6.6002 87144436
Émerainville - Pontault-Combault=48.8060,2.6180 87116046
Épanvilliers=46.2255,0.2358 87575357
Épernay=49.0463,3.9598 87171553
Épernon=48.6052,1.6813 87394114
Épierre - Saint-Léger=45.4570,6.2925 87741280
Épinal=48.1780,6.4418 87144006
Épinay - Villetaneuse=48.9584,2.3287 87271122
Épinay - Villetaneuse T11=48.9583,2.3285 87697300
Épinay-sur-Orge=48.6695,2.3318 87545228
Épinay-sur-Seine=48.9542,2.3026 87271148
Épinay-sur-Seine T11=48.9544,2.3018 87697292
Épluches=49.0549,2.1226 87276147
Épône - Mézières=48.9631,1.8086 87386763
Éragny - Neuville=49.0182,2.0910 87381418
Étain=49.2075,5.6398 87175794
Étainhus - Saint-Romain=49.5612,0.3310 87413328
Étalans=47.1559,6.2706 87718536
Étampes=48.4367,2.1595 87545137
Étang-sur-Arroux=46.8679,4.1838 87694141
Étaples - Le Touquet=50.5169,1.6423 87317065
Étigny - Véron=48.1387,3.2904 87683201
Étival-Clairefontaine=48.3672,6.8770 87144642
Étriché - Châteauneuf=47.6567,-0.4609 87484154
Étréchy=48.4937,2.1943 87545145
Évian-les-Bains=46.3979,6.5775 87745679
Évreux Normandie=49.0187,1.1496 87387001
Évron=48.1555,-0.3973 87478552
Évry Val de Seine=48.6344,2.4521 87681361
Évry-Courcouronnes=48.6255,2.4286 87681387
]]
