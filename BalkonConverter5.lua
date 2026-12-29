if not game:IsLoaded() then game.Loaded:Wait() end
if game.PlaceId ~= 537413528 then
	print("[BALKON] Not Build a Boat, skipped")
	return
end
while not game:GetService("Players").LocalPlayer do task.wait() end
local HttpService = game:GetService("HttpService")
local CoreGui = game:GetService("CoreGui")
if gethui then
	local ok, hidden = pcall(gethui)
	if ok and hidden then CoreGui = hidden end
end
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local LocalPlayer = Players.LocalPlayer
MIN_BLOCK_SIZE = 0.05
EDGE_GAP = 0.35
EDGE_LIFT = 0
MAX_FILL = 24
FRAME_BUDGET = 0.012
WELD_EPS = 0.001
TOL = 1e-4
FACE_LIFT = 0
local connections = {}
function connect(signal, fn)
	local c = signal:Connect(fn)
	table.insert(connections, c)
	return c
end
local lastWait = os.clock()
local currentJob = 0
local activeJob = nil
function breathe()
	if os.clock() - lastWait > (activeJob and 0.2 or FRAME_BUDGET) then
		RunService.Heartbeat:Wait()
		lastWait = os.clock()
	end
	if activeJob and activeJob ~= currentJob then
		error("cancelled", 0)
	end
end
local Solver = { margin = 0.09, fast = false, level = 0 }
do
	local GOOD_ENOUGH = 0.003
	local EPS_AREA = 2e-5
	local SMALL = { { 1.5, 1 }, { 2.5, 2 }, { 4, 3 } }
	local function area(p)
		local s, n = 0, #p
		for i = 1, n do
			local a, b = p[i], p[i % n + 1]
			s += a[1] * b[2] - a[2] * b[1]
		end
		return s / 2
	end
	local function clip(p, nx, ny, c)
		local out, n = {}, #p
		for i = 1, n do
			local a, b = p[i], p[i % n + 1]
			local da, db = nx * a[1] + ny * a[2] - c, nx * b[1] + ny * b[2] - c
			if da <= 0 then out[#out + 1] = a end
			if (da < 0 and db > 0) or (da > 0 and db < 0) then
				local t = da / (da - db)
				out[#out + 1] = { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t }
			end
		end
		return out
	end
	local function piece(p)
		if #p < 3 then return nil end
		local a = area(p)
		if a < EPS_AREA then return nil end
		local cx, cy = 0, 0
		for _, q in ipairs(p) do cx += q[1] cy += q[2] end
		cx, cy = cx / #p, cy / #p
		local r = 0
		for _, q in ipairs(p) do
			r = math.max(r, math.sqrt((q[1] - cx) ^ 2 + (q[2] - cy) ^ 2))
		end
		return { p = p, area = a, cx = cx, cy = cy, r = r }
	end
	local function build(T, th, a, b)
		a, b = math.clamp(a, 0, 1), math.clamp(b, 0, 1)
		if b <= a then return nil end
		local ux, uy = math.cos(th), math.sin(th)
		local X, Y = {}, {}
		local xmin, xmax = math.huge, -math.huge
		for i = 1, 3 do
			X[i] = T[i][1] * ux + T[i][2] * uy
			Y[i] = T[i][2] * ux - T[i][1] * uy
			xmin, xmax = math.min(xmin, X[i]), math.max(xmax, X[i])
		end
		local x0, x1 = xmin + (xmax - xmin) * a, xmin + (xmax - xmin) * b
		if x1 - x0 < MIN_BLOCK_SIZE then return nil end
		local function section(x)
			local lo, hi = math.huge, -math.huge
			for i = 1, 3 do
				local j = i % 3 + 1
				local dx = X[j] - X[i]
				if math.abs(dx) < 1e-9 then
					if math.abs(x - X[i]) < 1e-7 then
						lo, hi = math.min(lo, Y[i], Y[j]), math.max(hi, Y[i], Y[j])
					end
				else
					local t = (x - X[i]) / dx
					if t >= -1e-9 and t <= 1 + 1e-9 then
						local y = Y[i] + (Y[j] - Y[i]) * t
						lo, hi = math.min(lo, y), math.max(hi, y)
					end
				end
			end
			return lo, hi
		end
		local l0, h0 = section(x0)
		local l1, h1 = section(x1)
		local y0, y1 = math.max(l0, l1), math.min(h0, h1)
		if y1 - y0 < MIN_BLOCK_SIZE then return nil end
		local w, d = x1 - x0, y1 - y0
		local mx, my = (x0 + x1) / 2, (y0 + y1) / 2
		return {
			th = th, a = a, b = b, ux = ux, uy = uy,
			x0 = x0, x1 = x1, y0 = y0, y1 = y1, w = w, d = d,
			cx = mx * ux - my * uy, cy = mx * uy + my * ux,
			r = math.sqrt(w * w + d * d) / 2,
		}
	end
	local function near(q, r)
		local dx, dy, s = q.cx - r.cx, q.cy - r.cy, q.r + r.r
		return dx * dx + dy * dy < s * s
	end
	local function gain(holes, r)
		local ux, uy, total = r.ux, r.uy, 0
		for _, q in ipairs(holes) do
			if near(q, r) then
				local p = clip(q.p, -ux, -uy, -r.x0)
				if #p >= 3 then p = clip(p, ux, uy, r.x1) end
				if #p >= 3 then p = clip(p, uy, -ux, -r.y0) end
				if #p >= 3 then p = clip(p, -uy, ux, r.y1) end
				if #p >= 3 then total += area(p) end
			end
		end
		return total
	end
	local function subtract(holes, r)
		local out = {}
		local ux, uy = r.ux, r.uy
		local planes = {
			{ -ux, -uy, -r.x0 }, { ux, uy, r.x1 },
			{ uy, -ux, -r.y0 }, { -uy, ux, r.y1 },
		}
		for _, q in ipairs(holes) do
			if not near(q, r) then
				out[#out + 1] = q
			else
				local rest = q.p
				for _, h in ipairs(planes) do
					if #rest < 3 then break end
					local outside = piece(clip(rest, -h[1], -h[2], -h[3]))
					if outside then out[#out + 1] = outside end
					rest = clip(rest, h[1], h[2], h[3])
				end
			end
		end
		return out
	end
	local function total(holes)
		local s, big = 0, 0
		for _, q in ipairs(holes) do
			s += q.area
			big = math.max(big, q.area)
		end
		return s, big
	end
	local function refine(T, holes, r, score)
		local sa, sx = 0.12, 0.12
		while sx > 0.007 do
			local improved = false
			for _, m in ipairs({
				{ 0, sx, 0 }, { 0, -sx, 0 }, { 0, 0, sx }, { 0, 0, -sx },
				{ 0, sx, sx }, { 0, -sx, -sx }, { sa, 0, 0 }, { -sa, 0, 0 },
			}) do
				local c = build(T, r.th + m[1], r.a + m[2], r.b + m[3])
				if c then
					local s = gain(holes, c)
					if s > score + 1e-7 then
						r, score, improved = c, s, true
					end
				end
			end
			if not improved then sa /= 2 sx /= 2 end
		end
		return r, score
	end
	local CUTS = { 0, 0.18, 0.45, 0.75, 1 }
	local function place(T, holes, angles)
		local first, second, s1, s2 = nil, nil, 0, 0
		for _, th in ipairs(angles) do
			for i = 1, #CUTS - 1 do
				for j = i + 1, #CUTS do
					local c = build(T, th, CUTS[i], CUTS[j])
					if c then
						local s = gain(holes, c)
						if s > s1 then
							second, s2, first, s1 = first, s1, c, s
						elseif s > s2 then
							second, s2 = c, s
						end
					end
				end
			end
		end
		local sorted = table.clone(holes)
		table.sort(sorted, function(p, q) return p.area > q.area end)
		for h = 1, math.min(2, #sorted) do
			for _, th in ipairs(angles) do
				local ux, uy = math.cos(th), math.sin(th)
				local lo, hi = math.huge, -math.huge
				for i = 1, 3 do
					local x = T[i][1] * ux + T[i][2] * uy
					lo, hi = math.min(lo, x), math.max(hi, x)
				end
				local x0, x1 = math.huge, -math.huge
				for _, p in ipairs(sorted[h].p) do
					local x = p[1] * ux + p[2] * uy
					x0, x1 = math.min(x0, x), math.max(x1, x)
				end
				local c = build(T, th, (x0 - lo) / (hi - lo), (x1 - lo) / (hi - lo))
				if c then
					local s = gain(holes, c)
					if s > s1 then
						second, s2, first, s1 = first, s1, c, s
					elseif s > s2 then
						second, s2 = c, s
					end
				end
			end
		end
		if not first then return nil, 0 end
		first, s1 = refine(T, holes, first, s1)
		return first, s1
	end
	local function analyze(T)
		local side, ang = {}, {}
		for i = 1, 3 do
			local p, q = T[i], T[i % 3 + 1]
			local dx, dy = q[1] - p[1], q[2] - p[2]
			side[i] = math.sqrt(dx * dx + dy * dy)
			ang[i] = math.atan2(dy, dx)
		end
		local S = area(T)
		local info = { area = S, height = 2 * S / side[1], side = side }
		local biggest = math.deg(math.acos(math.clamp(
			(side[2] ^ 2 + side[3] ^ 2 - side[1] ^ 2) / (2 * side[2] * side[3]), -1, 1)))
		info.aspect = side[1] / info.height
		if info.aspect > 4 then
			info.kind = "needle"
		elseif biggest > 100 then
			info.kind = "obtuse"
		elseif biggest >= 80 then
			info.kind = "right"
		else
			info.kind = "acute"
		end
		local bis = {}
		for i = 1, 3 do
			local v, p, q = T[i], T[i % 3 + 1], T[(i + 1) % 3 + 1]
			local a = math.atan2(p[2] - v[2], p[1] - v[1])
			local b = math.atan2(q[2] - v[2], q[1] - v[1])
			bis[i] = math.atan2(math.sin(a) + math.sin(b), math.cos(a) + math.cos(b))
		end
		local q = math.pi / 2
		if info.kind == "needle" then
			info.angles = { ang[1], ang[2], ang[3], bis[1], bis[2] }
			info.starts = { ang[1], ang[2], ang[3] }
		elseif info.kind == "right" then
			info.angles = { ang[2], ang[2] + q, ang[1], bis[1], bis[2], bis[3] }
			info.starts = { ang[2], ang[1], bis[3] }
		elseif info.kind == "obtuse" then
			info.angles = { ang[1], ang[2], ang[3], bis[1], bis[2], bis[3] }
			info.starts = { ang[1], ang[2], ang[3] }
		else
			info.angles = { ang[1], ang[2], ang[3], bis[1] + q, bis[2] + q, bis[3] + q }
			info.starts = { ang[1], ang[2], ang[3] }
		end
		return info
	end
	local function inset(T, info, m)
		local a, b, c = info.side[2], info.side[3], info.side[1]
		local per = a + b + c
		local r = 2 * info.area / per
		if m >= r - 1e-4 then return nil end
		local ix = (T[1][1] * a + T[2][1] * b + T[3][1] * c) / per
		local iy = (T[1][2] * a + T[2][2] * b + T[3][2] * c) / per
		local k = 1 - m / r
		local out = {}
		for i = 1, 3 do
			out[i] = { ix + (T[i][1] - ix) * k, iy + (T[i][2] - iy) * k }
		end
		return out
	end
	local function holesAfter(start, rects, skip)
		local holes = start
		for i, r in ipairs(rects) do
			if i ~= skip then holes = subtract(holes, r) end
		end
		return holes
	end
	local function solve(T, N)
		local info = analyze(T)
		local size = 2 * info.area / (info.side[1] + info.side[2] + info.side[3]) / (Solver.margin / 0.45)
		local cap = nil
		for _, step in ipairs(SMALL) do
			if size <= step[1] then cap = step[2] break end
		end
		local minCount = cap or 4
		local limit = cap or math.max(N, 4)
		local target = { piece(inset(T, info, Solver.margin) or T) }
		if #target == 0 then return {} end
		local goal = math.min(target[1].area * GOOD_ENOUGH, 0.03)
		local useful = math.min(target[1].area * 0.0002, 0.004)
		local best, bestScore
		for _, th in ipairs({ info.starts[1], info.starts[2] }) do
			local rects, holes = {}, target
			for k = 1, math.min(2, limit) do
				local r, s = place(T, holes, k == 1 and { th } or info.angles)
				if not r or s < EPS_AREA then break end
				table.insert(rects, r)
				holes = subtract(holes, r)
				breathe()
			end
			local left, big = total(holes)
			local score = left + 0.5 * big
			if not bestScore or score < bestScore then best, bestScore = rects, score end
		end
		local rects = best
		local holes = holesAfter(target, rects)
		while #rects < limit and total(holes) > goal do
			local r, s = place(T, holes, info.angles)
			if not r or s < useful then break end
			table.insert(rects, r)
			holes = subtract(holes, r)
			breathe()
		end
		for _ = 1, 1 do
			local changed = false
			for i = 1, #rects do
				local others = holesAfter(target, rects, i)
				local old = gain(others, rects[i])
				local r, s = place(T, others, info.angles)
				local moved, ms = refine(T, others, rects[i], old)
				if ms > s then r, s = moved, ms end
				if r and s > old + target[1].area * 0.0005 then
					rects[i], changed = r, true
				end
				breathe()
			end
			if not changed then break end
		end
		if #rects < minCount then
			local full = holesAfter({ piece(T) }, rects)
			while #rects < minCount do
				local r, s = place(T, full, info.angles)
				if not r or s < EPS_AREA then break end
				table.insert(rects, r)
				full = subtract(full, r)
			end
		end
		return rects
	end
	local function width(q)
		local p, best = q.p, math.huge
		for i = 1, #p do
			local a, b = p[i], p[i % #p + 1]
			local dx, dy = b[1] - a[1], b[2] - a[2]
			local l = math.sqrt(dx * dx + dy * dy)
			if l > 1e-6 then
				local far = 0
				for _, v in ipairs(p) do
					far = math.max(far, math.abs((v[1] - a[1]) * dy - (v[2] - a[2]) * dx) / l)
				end
				best = math.min(best, far)
			end
		end
		return best
	end
	local function makeRect(th, x0, x1, y0, y1)
		local ux, uy = math.cos(th), math.sin(th)
		local w, d = x1 - x0, y1 - y0
		local mx, my = (x0 + x1) / 2, (y0 + y1) / 2
		return {
			th = th, ux = ux, uy = uy, x0 = x0, x1 = x1, y0 = y0, y1 = y1, w = w, d = d,
			cx = mx * ux - my * uy, cy = mx * uy + my * ux, r = math.sqrt(w * w + d * d) / 2,
		}
	end
	local function inside(T, th, x0, x1, y0, y1)
		local ux, uy = math.cos(th), math.sin(th)
		for i = 1, 3 do
			local a, b = T[i], T[i % 3 + 1]
			local dx, dy = b[1] - a[1], b[2] - a[2]
			local limit = -1e-6 * math.sqrt(dx * dx + dy * dy)
			for _, x in ipairs({ x0, x1 }) do
				for _, y in ipairs({ y0, y1 }) do
					local px, py = x * ux - y * uy, x * uy + y * ux
					if dx * (py - a[2]) - dy * (px - a[1]) < limit then return false end
				end
			end
		end
		return true
	end
	local function grow(T, th, box)
		for side = 1, 4 do
			local sign = (side == 1 or side == 3) and -1 or 1
			local low, high = 0, math.abs(T[2][1]) + math.abs(T[3][1]) + math.abs(T[3][2])
			for _ = 1, 14 do
				local mid = (low + high) / 2
				local try = { box[1], box[2], box[3], box[4] }
				try[side] += sign * mid
				if inside(T, th, try[1], try[2], try[3], try[4]) then low = mid else high = mid end
			end
			box[side] += sign * low
		end
		return makeRect(th, box[1], box[2], box[3], box[4])
	end
	local GAP = 0.004
	local function seal(T, info, rects)
		local inner = inset(T, info, Solver.margin)
		if not inner then return rects end
		local target = { piece(inner) }
		if #target == 0 then return rects end
		for i, r in ipairs(rects) do
			if not r.x0 then
				local mx, my = r.cx * r.ux + r.cy * r.uy, r.cy * r.ux - r.cx * r.uy
				rects[i] = makeRect(math.atan2(r.uy, r.ux), mx - r.w / 2, mx + r.w / 2, my - r.d / 2, my + r.d / 2)
			end
		end
		local holes = holesAfter(target, rects)
		local guard = 0
		while #holes > 0 and guard < 600 do
			guard += 1
			local big = 1
			for i = 2, #holes do
				if holes[i].area > holes[big].area then big = i end
			end
			local q = holes[big]
			if width(q) < GAP then
				table.remove(holes, big)
			else
				local angles = table.clone(info.angles)
				for i = 1, #q.p do
					local a, b = q.p[i], q.p[i % #q.p + 1]
					table.insert(angles, math.atan2(b[2] - a[2], b[1] - a[1]))
				end
				local best, bestGain, bestBox, bestAngle = nil, 0, nil, nil
				for _, th in ipairs(angles) do
					local ux, uy = math.cos(th), math.sin(th)
					local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
					for _, v in ipairs(q.p) do
						local x, y = v[1] * ux + v[2] * uy, v[2] * ux - v[1] * uy
						x0, x1 = math.min(x0, x), math.max(x1, x)
						y0, y1 = math.min(y0, y), math.max(y1, y)
					end
					local pad = math.max(0, MIN_BLOCK_SIZE - (x1 - x0)) / 2
					x0, x1 = x0 - pad, x1 + pad
					pad = math.max(0, MIN_BLOCK_SIZE - (y1 - y0)) / 2
					y0, y1 = y0 - pad, y1 + pad
					if inside(T, th, x0, x1, y0, y1) then
						local r = makeRect(th, x0, x1, y0, y1)
						local g = gain(holes, r)
						if g > bestGain then best, bestGain, bestBox, bestAngle = r, g, { x0, x1, y0, y1 }, th end
					end
				end
				if best then
					best = grow(T, bestAngle, bestBox)
					table.insert(rects, best)
					holes = subtract(holes, best)
				else
					local far, nx, ny, a0 = 0, 1, 0, q.p[1]
					for _, a in ipairs(q.p) do
						for _, b in ipairs(q.p) do
							local l = (a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2
							if l > far then far, nx, ny, a0 = l, b[1] - a[1], b[2] - a[2], a end
						end
					end
					local c = nx * (a0[1] + nx / 2) + ny * (a0[2] + ny / 2)
					table.remove(holes, big)
					local left, right = piece(clip(q.p, nx, ny, c)), piece(clip(q.p, -nx, -ny, -c))
					if left then table.insert(holes, left) end
					if right then table.insert(holes, right) end
				end
				breathe()
			end
		end
		for i = #rects, 1, -1 do
			local open = false
			for _, q in ipairs(holesAfter(target, rects, i)) do
				if width(q) >= GAP then open = true break end
			end
			if not open and #rects > 1 then table.remove(rects, i) end
		end
		return rects
	end
	local function single(T)
		local info = analyze(T)
		local r = 2 * info.area / (info.side[1] + info.side[2] + info.side[3])
		local size = r / (Solver.margin / 0.45)
		if size > 4 then return nil end
		local inner = inset(T, info, Solver.margin)
		local target = { piece(inner or T) }
		if #target == 0 then return {} end
		local best = place(T, target, info.angles)
		if not best then return nil end
		best = grow(T, best.th, { best.x0, best.x1, best.y0, best.y1 })
		for _, q in ipairs(subtract(target, best)) do
			if width(q) >= GAP then return nil end
		end
		return { best }
	end
	local cache = {}
	local FAST = { { 1, 0.5 }, { 2, 0.5 }, { 3, 0.5 }, { 1, 0.22 }, { 2, 0.22 }, { 3, 0.22 } }
	local function fastSolve(T, N)
		local out = {}
		for index = 1, math.min(N, #FAST) do
			local side, t = FAST[index][1], FAST[index][2]
			local A, B, C = T[side], T[side % 3 + 1], T[(side + 1) % 3 + 1]
			local dx, dy = B[1] - A[1], B[2] - A[2]
			local L = math.sqrt(dx * dx + dy * dy)
			local ux, uy = dx / L, dy / L
			local px = (C[1] - A[1]) * ux + (C[2] - A[2]) * uy
			local h = (C[2] - A[2]) * ux - (C[1] - A[1]) * uy
			local x0, x1 = math.max(0, t * px), math.min(L, L - t * (L - px))
			local w, d = x1 - x0, t * math.abs(h)
			if w >= MIN_BLOCK_SIZE and d >= MIN_BLOCK_SIZE then
				local mx, my = (x0 + x1) / 2, (h >= 0 and d or -d) / 2
				table.insert(out, {
					ux = ux, uy = uy, w = w, d = d,
					cx = A[1] + ux * mx - uy * my, cy = A[2] + uy * mx + ux * my,
				})
			end
		end
		return out
	end
	-- Заполнение цельной плоской фигуры (без деления на треугольники).
	-- tris: треугольники фигуры (CCW), loop: контур (CCW). Возвращает прямоугольники или nil.
	function Solver.fillPolygon(tris, loop, maxCount)
		local shape = {}
		for _, t in ipairs(tris) do
			local q = piece(t)
			if q then shape[#shape + 1] = q end
		end
		local n = #loop
		-- полосы у контура уже закрыты блоками рамки, вычитаем их
		local holes = shape
		for i = 1, n do
			local a, b = loop[i], loop[i % n + 1]
			local th = math.atan2(b[2] - a[2], b[1] - a[1])
			local ux, uy = math.cos(th), math.sin(th)
			local x0, x1 = a[1] * ux + a[2] * uy, b[1] * ux + b[2] * uy
			local y = a[2] * ux - a[1] * uy
			holes = subtract(holes, makeRect(th, x0, x1, y, y + Solver.margin))
		end
		local angles, seen = {}, {}
		for i = 1, n do
			local a, b = loop[i], loop[i % n + 1]
			local th = math.atan2(b[2] - a[2], b[1] - a[1]) % (math.pi / 2)
			local key = math.floor(th * 1000 + 0.5) % 1571
			if not seen[key] then
				seen[key] = true
				angles[#angles + 1] = th
			end
		end
		local cuts = n > 24 and {} or n > 12 and { 0.5 } or { 0.25, 0.5, 0.75 }
		-- для каждого угла строим все максимальные вписанные прямоугольники
		local candidates = {}
		for _, th in ipairs(angles) do
			local ux, uy = math.cos(th), math.sin(th)
			local P, base = {}, {}
			for i, p in ipairs(loop) do
				P[i] = { p[1] * ux + p[2] * uy, p[2] * ux - p[1] * uy }
				base[i] = P[i][1]
			end
			table.sort(base)
			local xs = { base[1] }
			for i = 2, n do
				local lo, hi = xs[#xs], base[i]
				if hi - lo > 1e-4 then
					for _, f in ipairs(cuts) do xs[#xs + 1] = lo + (hi - lo) * f end
					xs[#xs + 1] = hi
				end
			end
			for i = 1, #xs - 1 do
				for j = i + 1, #xs do
					local x0, x1 = xs[i], xs[j]
					if x1 - x0 >= MIN_BLOCK_SIZE then
						-- отрезки по Y, которые пересекает контур внутри полосы [x0, x1]
						local blocked, marks = {}, {}
						for k = 1, n do
							local a, b = P[k], P[k % n + 1]
							local dx = b[1] - a[1]
							local lo, hi = math.min(a[1], b[1]), math.max(a[1], b[1])
							if hi > x0 + 1e-7 and lo < x1 - 1e-7 then
								local y0 = a[2] + (b[2] - a[2]) * math.clamp((x0 - a[1]) / dx, 0, 1)
								local y1 = a[2] + (b[2] - a[2]) * math.clamp((x1 - a[1]) / dx, 0, 1)
								blocked[#blocked + 1] = { math.min(y0, y1), math.max(y0, y1) }
								marks[#marks + 1] = { a, b }
							end
						end
						table.sort(blocked, function(p, q) return p[1] < q[1] end)
						local top = blocked[1] and blocked[1][2]
						for k = 2, #blocked do
							local y0, y1 = top, blocked[k][1]
							if y1 - y0 >= MIN_BLOCK_SIZE then
								local mx, my, below = (x0 + x1) / 2, (y0 + y1) / 2, 0
								for _, e in ipairs(marks) do
									local a, b = e[1], e[2]
									if (a[1] > mx) ~= (b[1] > mx)
										and a[2] + (b[2] - a[2]) * (mx - a[1]) / (b[1] - a[1]) < my then
										below += 1
									end
								end
								if below % 2 == 1 then
									candidates[#candidates + 1] = makeRect(th, x0, x1, y0, y1)
								end
							end
							top = math.max(top, blocked[k][2])
						end
					end
				end
				breathe()
			end
		end
		table.sort(candidates, function(p, q) return p.w * p.d > q.w * q.d end)
		local function open()
			for _, q in ipairs(holes) do
				if width(q) >= GAP then return true end
			end
			return false
		end
		local function fits(th, box)
			local r = makeRect(th, box[1], box[2], box[3], box[4])
			return gain(shape, r) >= r.w * r.d - 1e-7
		end
		-- остатки в острых углах: прямоугольник по размеру дырки, растянутый внутри фигуры
		local function corner(index)
			local q = holes[index]
			local list = table.clone(angles)
			for i = 1, #q.p do
				local a, b = q.p[i], q.p[i % #q.p + 1]
				table.insert(list, math.atan2(b[2] - a[2], b[1] - a[1]))
			end
			local best, bestGain = nil, 0
			for _, th in ipairs(list) do
				local ux, uy = math.cos(th), math.sin(th)
				local box = { math.huge, -math.huge, math.huge, -math.huge }
				for _, v in ipairs(q.p) do
					local x, y = v[1] * ux + v[2] * uy, v[2] * ux - v[1] * uy
					box[1], box[2] = math.min(box[1], x), math.max(box[2], x)
					box[3], box[4] = math.min(box[3], y), math.max(box[4], y)
				end
				for k = 1, 3, 2 do
					local pad = math.max(0, MIN_BLOCK_SIZE - (box[k + 1] - box[k])) / 2
					box[k], box[k + 1] = box[k] - pad, box[k + 1] + pad
				end
				if fits(th, box) then
					for side = 1, 4 do
						local sign = (side == 1 or side == 3) and -1 or 1
						local low, high = 0, 64
						for _ = 1, 16 do
							local mid = (low + high) / 2
							local try = table.clone(box)
							try[side] += sign * mid
							if fits(th, try) then low = mid else high = mid end
						end
						box[side] += sign * low
					end
					local r = makeRect(th, box[1], box[2], box[3], box[4])
					local g = gain(holes, r)
					if g > bestGain then best, bestGain = r, g end
				end
			end
			return best
		end
		local start, rects, guard = holes, {}, 0
		while open() do
			guard += 1
			if #rects >= maxCount or guard > 300 then return nil end
			local best, bestGain = nil, EPS_AREA
			for index, r in ipairs(candidates) do
				if r.w * r.d <= bestGain then break end
				local g = gain(holes, r)
				if g > bestGain then best, bestGain = r, g end
				if index % 200 == 0 then breathe() end
			end
			if not best then
				local big = nil
				for i, q in ipairs(holes) do
					if width(q) >= GAP and (not big or q.area > holes[big].area) then big = i end
				end
				best = corner(big)
				if not best then
					-- не влезает целиком: делим дырку пополам по длинной стороне
					local q = table.remove(holes, big)
					local far, nx, ny, a0 = 0, 1, 0, q.p[1]
					for _, a in ipairs(q.p) do
						for _, b in ipairs(q.p) do
							local l = (a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2
							if l > far then far, nx, ny, a0 = l, b[1] - a[1], b[2] - a[2], a end
						end
					end
					local c = nx * (a0[1] + nx / 2) + ny * (a0[2] + ny / 2)
					for _, half in ipairs({ clip(q.p, nx, ny, c), clip(q.p, -nx, -ny, -c) }) do
						local part = piece(half)
						if part then holes[#holes + 1] = part end
					end
				end
			end
			if best then
				rects[#rects + 1] = best
				holes = subtract(holes, best)
			end
			breathe()
		end
		-- убираем лишние блоки
		for i = #rects, 1, -1 do
			local needed = false
			for _, q in ipairs(holesAfter(start, rects, i)) do
				if width(q) >= GAP then needed = true break end
			end
			if not needed then table.remove(rects, i) end
		end
		return rects
	end
	function Solver.fill(a, b, c, N)
		local ab, bc, ca = (b - a).Magnitude, (c - b).Magnitude, (a - c).Magnitude
		if bc > ab and bc >= ca then
			a, b, c = b, c, a
		elseif ca > ab and ca > bc then
			a, b, c = c, a, b
		end
		local L = (b - a).Magnitude
		if L < MIN_BLOCK_SIZE then return {} end
		local U = (b - a) / L
		local px = (c - a):Dot(U)
		local side = (c - a) - U * px
		local h = side.Magnitude
		if h < MIN_BLOCK_SIZE then return {} end
		local V = side / h
		local key = string.format("%d_%.3f_%.3f_%.3f_%.3f", N, L, px, h, Solver.margin)
		local rects
		if Solver.fast then key = "F" .. key end
		rects = cache[key]
		if not rects then
			local T = { { 0, 0 }, { L, 0 }, { px, h } }
			rects = single(T)
		end
		if not rects then
			local T = { { 0, 0 }, { L, 0 }, { px, h } }
			rects = seal(T, analyze(T), Solver.fast and fastSolve(T, N) or solve(T, N))
			cache[key] = rects
		end
		local out = {}
		for _, r in ipairs(rects) do
			table.insert(out, {
				center = a + U * r.cx + V * r.cy,
				x = U * r.ux + V * r.uy,
				y = V * r.ux - U * r.uy,
				w = r.w,
				d = r.d,
			})
		end
		return out
	end
end
MERGE_FLAT = true
local Geo = {}
do
	local function weld(vertices)
		local cells, remap = {}, {}
		for i, v in ipairs(vertices) do
			local x = math.floor(v.X / WELD_EPS)
			local y = math.floor(v.Y / WELD_EPS)
			local z = math.floor(v.Z / WELD_EPS)
			local found = nil
			for dx = -1, 1 do
				for dy = -1, 1 do
					for dz = -1, 1 do
						local list = cells[(x + dx) .. "," .. (y + dy) .. "," .. (z + dz)]
						if list and not found then
							for _, j in ipairs(list) do
								if (vertices[j] - v).Magnitude <= WELD_EPS then found = j break end
							end
						end
					end
				end
			end
			if not found then
				found = i
				local key = x .. "," .. y .. "," .. z
				cells[key] = cells[key] or {}
				table.insert(cells[key], i)
			end
			remap[i] = found
			if i % 200 == 0 then breathe() end
		end
		return remap
	end
	local function edgeKey(i, j)
		if i < j then return i .. "_" .. j end
		return j .. "_" .. i
	end
	local function asRect(vertices, list)
		local n = list[1].n
		local points, area = {}, 0
		for _, t in ipairs(list) do
			local a, b, c = vertices[t[1]], vertices[t[2]], vertices[t[3]]
			area += (b - a):Cross(c - a).Magnitude / 2
			table.insert(points, a)
			table.insert(points, b)
			table.insert(points, c)
		end
		local origin = points[1]
		local tried = {}
		for _, t in ipairs(list) do
			for k = 1, 3 do
				local e = vertices[t[k % 3 + 1]] - vertices[t[k]]
				local u = (e - n * e:Dot(n)).Unit
				local v = n:Cross(u)
				local key = string.format("%.3f_%.3f_%.3f", u.X, u.Y, u.Z)
				if not tried[key] then
					tried[key] = true
					local x0, x1, y0, y1 = 0, 0, 0, 0
					for _, p in ipairs(points) do
						local x, y = (p - origin):Dot(u), (p - origin):Dot(v)
						x0, x1 = math.min(x0, x), math.max(x1, x)
						y0, y1 = math.min(y0, y), math.max(y1, y)
					end
					local box = (x1 - x0) * (y1 - y0)
					if math.abs(box - area) <= box * 0.002 and x1 - x0 >= MIN_BLOCK_SIZE and y1 - y0 >= MIN_BLOCK_SIZE then
						local o = origin + u * x0 + v * y0
						local w, h = x1 - x0, y1 - y0
						return {
							n = n, x = u, y = v, w = w, h = h, plane = list[1].plane, plane = list[1].plane,
							center = o + u * (w / 2) + v * (h / 2),
							corners = { o, o + u * w, o + u * w + v * h, o + v * h },
						}
					end
				end
			end
		end
		return nil
	end
	-- Собирает из плоской области одну фигуру с общим контуром
	local function outlineRegion(vertices, region, uses)
		local directed, count = {}, {}
		for _, t in ipairs(region) do
			for k = 1, 3 do
				local i, j = t[k], t[k % 3 + 1]
				local key = i .. ">" .. j
				if directed[key] then return nil end
				directed[key] = { i = i, j = j, c = t[(k + 1) % 3 + 1] }
				count[t[k]] = (count[t[k]] or 0) + 1
			end
		end
		local nextOf, border, start = {}, 0, nil
		for _, t in ipairs(region) do
			for k = 1, 3 do
				local i, j = t[k], t[k % 3 + 1]
				if not directed[j .. ">" .. i] then
					if nextOf[i] then return nil end
					nextOf[i] = directed[i .. ">" .. j]
					border += 1
					start = start or i
				end
			end
		end
		local loop, v = {}, start
		repeat
			local e = nextOf[v]
			if not e then return nil end
			loop[#loop + 1] = v
			v = e.j
		until v == start or #loop > border
		-- только один контур без дыр
		if #loop ~= border then return nil end
		-- убираем точки на прямой, не нужные соседним граням
		local k = 1
		while k <= #loop and #loop > 3 do
			local i, j, l = loop[(k - 2) % #loop + 1], loop[k], loop[k % #loop + 1]
			local a, b = vertices[j] - vertices[i], vertices[l] - vertices[j]
			if (not uses or uses[j] == count[j]) and a:Cross(b).Magnitude <= 1e-5 * a.Magnitude * b.Magnitude and a:Dot(b) > 0 then
				table.remove(loop, k)
			else
				k += 1
			end
		end
		if #loop > 48 then return nil end
		local edges = {}
		for index, i in ipairs(loop) do
			local j = loop[index % #loop + 1]
			local prev = loop[(index - 2) % #loop + 1]
			local nxt = loop[(index + 1) % #loop + 1]
			local e = nextOf[i]
			-- c: третья вершина треугольника у этого ребра (для высоты)
			local c = e.c
			if e.j ~= j then
				for _, t in ipairs(region) do
					for s = 1, 3 do
						if t[s] == i then
							local other = t[(s + 1) % 3 + 1]
							if other ~= j then c = other end
						end
					end
				end
			end
			edges[index] = { i = i, j = j, c = c, prev = prev, nxt = nxt }
		end
		return loop, edges
	end
	local function wholeShape(vertices, region, uses, budget)
		local loop, edges = outlineRegion(vertices, region, uses)
		if not loop then return nil end
		local n = region[1].n
		local origin = vertices[loop[1]]
		local U = vertices[loop[2]] - origin
		U = (U - n * U:Dot(n)).Unit
		local V = n:Cross(U)
		local function flat(i)
			local d = vertices[i] - origin
			return { d:Dot(U), d:Dot(V) }
		end
		-- цена старого способа: заливка каждого треугольника + рамки всех рёбер
		local old, keys = 0, {}
		for _, t in ipairs(region) do
			old += #Solver.fill(vertices[t[1]], vertices[t[2]], vertices[t[3]], budget)
			for k = 1, 3 do
				local key = edgeKey(t[k], t[k % 3 + 1])
				if not keys[key] then
					keys[key] = true
					old += 1
				end
			end
			breathe()
		end
		local flatTris, flatLoop = {}, {}
		for _, t in ipairs(region) do
			flatTris[#flatTris + 1] = { flat(t[1]), flat(t[2]), flat(t[3]) }
		end
		for i, id in ipairs(loop) do flatLoop[i] = flat(id) end
		local rects = Solver.fillPolygon(flatTris, flatLoop, old - #loop - 1)
		if not rects then return nil end
		local fill = {}
		for _, r in ipairs(rects) do
			fill[#fill + 1] = {
				center = origin + U * r.cx + V * r.cy,
				x = U * r.ux + V * r.uy,
				y = V * r.ux - U * r.uy,
				w = r.w,
				d = r.d,
			}
		end
		return { n = n, plane = region[1].plane, loop = loop, edges = edges, fill = fill }
	end
	local function mergeFlat(vertices, tris, budget)
		local byEdge, uses = {}, {}
		for _, t in ipairs(tris) do
			for k = 1, 3 do uses[t[k]] = (uses[t[k]] or 0) + 1 end
		end
		for _, t in ipairs(tris) do
			for k = 1, 3 do
				local key = edgeKey(t[k], t[k % 3 + 1])
				byEdge[key] = byEdge[key] or {}
				table.insert(byEdge[key], t)
			end
		end
		local function neighbours(t, seed)
			local out = {}
			local p0 = vertices[seed[1]]
			for k = 1, 3 do
				for _, o in ipairs(byEdge[edgeKey(t[k], t[k % 3 + 1])]) do
					local flat = o ~= t and o.n:Dot(seed.n) > 0.99995
					for i = 1, 3 do
						if flat and math.abs((vertices[o[i]] - p0):Dot(seed.n)) > 0.005 then flat = false end
					end
					if flat then table.insert(out, o) end
				end
			end
			return out
		end
		local rects, rest, shapes, seen = {}, {}, {}, {}
		local counter = 0
		for _, seed in ipairs(tris) do
			if not seen[seed] then
				seen[seed] = true
				local region, head = { seed }, 1
				while head <= #region do
					for _, o in ipairs(neighbours(region[head], seed)) do
						if not seen[o] then
							seen[o] = true
							table.insert(region, o)
						end
					end
					head += 1
					counter += 1
					if counter % 50 == 0 then breathe() end
				end
				local whole = asRect(vertices, region)
				local shape = not whole and #region > 1 and wholeShape(vertices, region, uses, budget)
				if whole then
					table.insert(rects, whole)
				elseif shape then
					table.insert(shapes, shape)
				else
					local inRegion, used = {}, {}
					for _, t in ipairs(region) do inRegion[t] = true end
					for _, t in ipairs(region) do
						if not used[t] then
							for _, o in ipairs(neighbours(t, seed)) do
								if inRegion[o] and not used[o] then
									local pair = asRect(vertices, { t, o })
									if pair then
										used[t], used[o] = true, true
										table.insert(rects, pair)
										break
									end
								end
							end
							if not used[t] then
								used[t] = true
								table.insert(rest, t)
							end
						end
					end
				end
			end
		end
		local merged = true
		while merged do
			merged = false
			local i = 1
			while i <= #rects do
				local a = rects[i]
				for j = #rects, i + 1, -1 do
					local b = rects[j]
					if a.n:Dot(b.n) > 0.99995 and math.abs((b.center - a.center):Dot(a.n)) <= 0.005
						and (b.center - a.center).Magnitude <= (a.w + a.h + b.w + b.h) / 2 then
						local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
						for _, list in ipairs({ a.corners, b.corners }) do
							for _, p in ipairs(list) do
								local x, y = (p - a.center):Dot(a.x), (p - a.center):Dot(a.y)
								x0, x1 = math.min(x0, x), math.max(x1, x)
								y0, y1 = math.min(y0, y), math.max(y1, y)
							end
						end
						local w, h = x1 - x0, y1 - y0
						if math.abs(w * h - a.w * a.h - b.w * b.h) <= w * h * 0.001 then
							local o = a.center + a.x * x0 + a.y * y0
							a = {
								n = a.n, x = a.x, y = a.y, w = w, h = h, plane = a.plane,
								center = o + a.x * (w / 2) + a.y * (h / 2),
								corners = { o, o + a.x * w, o + a.x * w + a.y * h, o + a.y * h },
							}
							rects[i] = a
							table.remove(rects, j)
							merged = true
						end
					end
				end
				i += 1
				breathe()
			end
		end
		return rects, rest, shapes
	end
	local function triangulate(vertices, ids)
		local out, list = {}, table.clone(ids)
		if #list > 3 then
			local normal = Vector3.zero
			for k = 1, #list do
				normal += vertices[list[k]]:Cross(vertices[list[k % #list + 1]])
			end
			local function turn(a, b, p)
				return (b - a):Cross(p - a):Dot(normal)
			end
			local guard = 0
			while #list > 3 and guard < 2000 do
				guard += 1
				local found = false
				for i = 1, #list do
					local i1, i2, i3 = list[(i - 2) % #list + 1], list[i], list[i % #list + 1]
					local a, b, c = vertices[i1], vertices[i2], vertices[i3]
					local ear = turn(a, b, c) > 1e-9
					if ear then
						for _, j in ipairs(list) do
							local p = vertices[j]
							if j ~= i1 and j ~= i2 and j ~= i3 and turn(a, b, p) > 0 and turn(b, c, p) > 0 and turn(c, a, p) > 0 then
								ear = false
								break
							end
						end
					end
					if ear then
						table.insert(out, { i1, i2, i3 })
						table.remove(list, i)
						found = true
						break
					end
				end
				if not found then break end
			end
		end
		for j = 2, #list - 1 do
			table.insert(out, { list[1], list[j], list[j + 1] })
		end
		return out
	end
	function Geo.solid(vertices, faces, thick, budget, records, newGroup, noFill)
		local remap = weld(vertices)
		local tris = {}
		local skipped = 0
		for faceIndex, face in ipairs(faces) do
			local ids = {}
			for _, i in ipairs(face) do table.insert(ids, remap[i]) end
			for _, triangle in ipairs(triangulate(vertices, ids)) do
				local i1, i2, i3 = triangle[1], triangle[2], triangle[3]
				local a, b, c = vertices[i1], vertices[i2], vertices[i3]
				local cr = (b - a):Cross(c - a)
				if cr.Magnitude > 1e-8 then
					table.insert(tris, { i1, i2, i3, n = cr.Unit, plane = Geo.planes[faceIndex] })
				else
					skipped += 1
				end
			end
		end
		local th = math.max(MIN_BLOCK_SIZE, thick)
		Solver.margin = th * 0.45
		if noFill then
			Geo.edges(vertices, faces, thick, records, newGroup, Geo.planes, false, nil, false)
			return skipped
		end
		local rects, rest, shapes = {}, tris, {}
		if MERGE_FLAT and not Geo.split and not noFill then rects, rest, shapes = mergeFlat(vertices, tris, budget) end
		local points, outline, outlinePlanes, triIds = table.clone(vertices), {}, {}, {}
		for _, t in ipairs(rest) do
			table.insert(outline, { t[1], t[2], t[3] })
			outlinePlanes[#outline] = t.plane
			t.tri = Geo.newTri()
			triIds[#outline] = t.tri
		end
		for _, s in ipairs(shapes) do
			s.tri = Geo.newTri()
			table.insert(outline, s.loop)
			outlinePlanes[#outline] = s.plane
			triIds[#outline] = s.tri
		end
		local reach = Geo.edgesSolid(points, outline, thick, records, newGroup, outlinePlanes, true, triIds)
		local counter = 0
		for _, rect in ipairs(rects) do
			table.insert(records, {
				cf = CFrame.fromMatrix(rect.center - rect.n * (th / 2 - FACE_LIFT), rect.x, rect.y, rect.n),
				size = Vector3.new(rect.w, rect.h, th),
				group = newGroup(),
				plane = rect.plane,
			})
		end
		local firstSide = {}
		local framed = {}
		for _, t in ipairs(rest) do
			local edges = {}
			for k = 1, 3 do
				local c = t[(k + 1) % 3 + 1]
				edges[k] = { i = t[k], j = t[k % 3 + 1], c = c, prev = c, nxt = c }
			end
			framed[#framed + 1] = { n = t.n, plane = t.plane, tri = t.tri, edges = edges }
		end
		for _, s in ipairs(shapes) do framed[#framed + 1] = s end
		for _, t in ipairs(framed) do
			local group = nil
			for _, edge in ipairs(t.edges) do
				local i, j = edge.i, edge.j
				local a, b = vertices[i], vertices[j]
				local length = (b - a).Magnitude
				if length >= MIN_BLOCK_SIZE then
					local dir = (b - a) / length
					local inward = t.n:Cross(dir).Unit
					local key = edgeKey(i, j)
					local first = firstSide[key]
					local need = false
					local c = vertices[edge.c]
					local function setback(v, other, width)
						local e1, e2 = other - v, vertices[v == a and edge.prev or edge.nxt] - v
						local sin = e1:Cross(e2).Magnitude
						if sin < 1e-9 then return 0 end
						local vi = v == a and i or j
						if reach[key] and reach[key][vi] then return 0 end
						return math.min(width * math.max(EDGE_GAP, e1:Dot(e2) / sin), length * 0.4)
					end
					local function trimmed(width)
						local t1, t2 = setback(a, b, width), setback(b, a, width)
						return math.max(MIN_BLOCK_SIZE, length - t1 - t2), dir * ((t1 - t2) / 2)
					end
					if not first then
						firstSide[key] = { n = t.n, m = inward }
					else
						local cosT = first.m:Dot(inward)
						local bend = inward - first.m * cosT
						need = bend.Magnitude > 0.02 or cosT > 0
						if cosT > 0.02 and bend.Magnitude > 0.02 and bend:Dot(first.n) <= 0 then
							local fn = first.n
							local back = first.m
							local d1 = back:Cross(fn).Unit
							group = group or newGroup()
							local len, shift = trimmed(th)
							table.insert(records, {
								cf = CFrame.fromMatrix((a + b) / 2 + shift + back * (th / 2) - fn * (th / 2), d1, fn:Cross(d1), fn),
								size = Vector3.new(len, th, th),
								group = group,
								plane = t.plane,
								tri = t.tri,
							})
						end
					end
					if need then
						local height = (b - a):Cross(c - a).Magnitude / length
						local width = math.max(MIN_BLOCK_SIZE, math.min(th, height))
						group = group or newGroup()
						local len, shift = trimmed(width)
						table.insert(records, {
							cf = CFrame.fromMatrix((a + b) / 2 + shift + inward * (width / 2) - t.n * (th / 2 - EDGE_LIFT), dir, inward, t.n),
							size = Vector3.new(len, width, th),
							group = group,
							plane = t.plane,
							tri = t.tri,
						})
					end
				end
			end
		end
		for _, s in ipairs(shapes) do
			local group, n = newGroup(), s.n
			for _, r in ipairs(s.fill) do
				local x = (r.x - n * r.x:Dot(n)).Unit
				table.insert(records, {
					cf = CFrame.fromMatrix(r.center - n * (th / 2 - FACE_LIFT), x, n:Cross(x).Unit, n),
					size = Vector3.new(r.w, r.d, th),
					group = group,
					plane = s.plane,
					tri = s.tri,
				})
			end
		end
		for index, t in ipairs(noFill and {} or rest) do
			if Geo.onProgress then Geo.onProgress(index, #rest) end
			breathe()
			local a, b, c = vertices[t[1]], vertices[t[2]], vertices[t[3]]
			local fill = Solver.fill(a, b, c, budget)
			local group = newGroup()
			local n = t.n
			for _, r in ipairs(fill) do
				local x = (r.x - n * r.x:Dot(n)).Unit
				local y = n:Cross(x).Unit
				table.insert(records, {
					cf = CFrame.fromMatrix(r.center - n * (th / 2 - FACE_LIFT), x, y, n),
					size = Vector3.new(r.w, r.d, th),
					group = group,
					plane = t.plane,
					tri = t.tri,
				})
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
		return skipped
	end
	local function cornerAngle(prev, at, nxt)
		local a, b = prev - at, nxt - at
		if a.Magnitude < 1e-9 or b.Magnitude < 1e-9 then return math.pi / 2 end
		return math.acos(math.clamp(a.Unit:Dot(b.Unit), -1, 1))
	end
	function Geo.edges(vertices, faces, thick, records, newGroup, planes, fromSolid, triIds, sharpOnly, blocks)
		planes = planes or Geo.planes
		local remap = weld(vertices)
		local edges, order = {}, {}
		local counter = 0
		for faceIndex, face in ipairs(faces) do
			local ids = {}
			for _, i in ipairs(face) do
				if ids[#ids] ~= remap[i] then table.insert(ids, remap[i]) end
			end
			if #ids > 1 and ids[1] == ids[#ids] then table.remove(ids) end
			local count = #ids
			if count >= 3 then
				local normal = Vector3.zero
				for k = 1, count do
					normal += (vertices[ids[k]] - vertices[ids[1]]):Cross(vertices[ids[k % count + 1]] - vertices[ids[1]])
				end
				if normal.Magnitude > 1e-9 then
					normal = normal.Unit
					local angles = {}
					for k = 1, count do
						local p, v, q = vertices[ids[(k - 2) % count + 1]], vertices[ids[k]], vertices[ids[k % count + 1]]
						angles[k] = cornerAngle(p, v, q)
						-- вогнутый угол (> 180) не должен укорачивать рамку
						if (v - p):Cross(q - v):Dot(normal) < -1e-9 then angles[k] = 2 * math.pi - angles[k] end
					end
					for k = 1, count do
						local nk = k % count + 1
						local i, j = ids[k], ids[nk]
						local key = edgeKey(i, j)
						if not edges[key] then
							edges[key] = { i = math.min(i, j), j = math.max(i, j), faces = {} }
							table.insert(order, edges[key])
						end
						local dir = (vertices[j] - vertices[i]).Unit
						table.insert(edges[key].faces, {
							tri = triIds and triIds[faceIndex] or nil,
							mate = {
								[i] = edgeKey(ids[(k - 2) % count + 1], i),
								[j] = edgeKey(j, ids[nk % count + 1]),
							},
							plane = planes[faceIndex],
							angles = { [i] = angles[k], [j] = angles[nk] },
							n = normal,
							m = normal:Cross(dir).Unit,
							weight = (angles[k] + angles[nk]) / 2,
						})
					end
				end
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
		if sharpOnly then
			-- диагонали плоских граней не являются рёбрами модели
			local sharp = {}
			for _, edge in ipairs(order) do
				local f1, f2 = edge.faces[1], edge.faces[2]
				if not (#edge.faces == 2 and f1.n:Dot(f2.n) > 0.999) then table.insert(sharp, edge) end
			end
			order = sharp
		end
		local reach, sorted = {}, {}
		for index, edge in ipairs(order) do
			sorted[index] = { edge = edge, index = index, len = (vertices[edge.j] - vertices[edge.i]).Magnitude }
		end
		table.sort(sorted, function(p, q)
			if math.abs(p.len - q.len) > 1e-6 then return p.len > q.len end
			return p.index < q.index
		end)
		for _, item in ipairs(sorted) do
			local edge = item.edge
			local key = edgeKey(edge.i, edge.j)
			reach[key] = {}
			for _, v in ipairs({ edge.i, edge.j }) do
				local free = true
				for _, f in ipairs(edge.faces) do
					local angle = f.angles[v]
					local mate = reach[f.mate[v]]
					if angle and angle < math.pi / 2 - 1e-3 and mate and mate[v] then free = false end
				end
				reach[key][v] = free
			end
		end
		local half = thick / 2
		for _, edge in ipairs(order) do
			local p1, p2 = vertices[edge.i], vertices[edge.j]
			local length = (p2 - p1).Magnitude
			if length > WELD_EPS then
				local dir = (p2 - p1) / length
				local f1, f2 = edge.faces[1], edge.faces[2]
				local weighted = Vector3.zero
				for _, f in ipairs(edge.faces) do weighted += f.n * f.weight end
				if weighted.Magnitude < 1e-6 then weighted = f1.n end
				weighted = (weighted - dir * weighted:Dot(dir)).Unit
				local X, Y, alpha = f1.m, -weighted, half
				if #edge.faces == 1 then
					Y = -f1.n
				elseif #edge.faces == 2 then
					local cosT = math.clamp(f1.m:Dot(f2.m), -1, 1)
					local rest = f2.m - f1.m * cosT
					if rest.Magnitude > 0.02 then
						Y = rest.Unit
						if Y:Dot(f1.n) > 0 then
							Y = -f1.n
						else
							local sinT = math.sqrt(1 - cosT * cosT)
							alpha = half * (sinT + math.abs(cosT) + cosT) / sinT
							alpha = math.min(alpha, half)
						end
					elseif cosT < 0 then
						alpha = 0
					end
				end
				X = (X - Y * X:Dot(Y)).Unit
				local reached = reach[edgeKey(edge.i, edge.j)]
				local function setback(v)
					if reached[v] then return 0 end
					local far = thick * EDGE_GAP
					for _, f in ipairs(edge.faces) do
						local angle = f.angles[v]
						if angle and angle > 1e-3 and angle < math.pi / 2 then
							far = math.max(far, (math.abs(alpha) + half) / math.tan(angle))
						end
					end
					return far
				end
				local t1, t2, width = 0, 0, thick -- блок идёт от вершины до вершины
				if t1 + t2 > length * 0.8 then
					local k = length * 0.8 / (t1 + t2)
					t1, t2, width, alpha = t1 * k, t2 * k, math.max(MIN_BLOCK_SIZE, thick * k), alpha * k
				end
				local size = math.max(MIN_BLOCK_SIZE, length - t1 - t2)
				local center = (p1 + p2) / 2 + dir * ((t1 - t2) / 2) + X * alpha + Y * half
				local side = dir:Cross(Y).Unit
				if fromSolid then center -= Y * EDGE_LIFT end
				if blocks then
					blocks[edgeKey(edge.i, edge.j)] = { center = center, side = side, up = Y, width = width, thick = thick }
				end
				table.insert(records, {
					cf = CFrame.fromMatrix(center, side, Y, side:Cross(Y)),
					size = Vector3.new(width, thick, size),
					group = newGroup(),
					plane = f1.plane,
					tri = f1.tri or (not fromSolid and Geo.newTri()) or nil,
				})
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
		return reach
	end
	function Geo.edgesSolid(vertices, faces, thick, records, newGroup, planes, fromSolid, triIds)
		planes = planes or Geo.planes
		local remap = weld(vertices)
		local edges, order = {}, {}
		local counter = 0
		for faceIndex, face in ipairs(faces) do
			local ids = {}
			for _, i in ipairs(face) do
				if ids[#ids] ~= remap[i] then table.insert(ids, remap[i]) end
			end
			if #ids > 1 and ids[1] == ids[#ids] then table.remove(ids) end
			local count = #ids
			if count >= 3 then
				local normal = Vector3.zero
				for k = 1, count do
					normal += vertices[ids[k]]:Cross(vertices[ids[k % count + 1]])
				end
				if normal.Magnitude > 1e-9 then
					normal = normal.Unit
					local angles = {}
					for k = 1, count do
						local p, v, q = vertices[ids[(k - 2) % count + 1]], vertices[ids[k]], vertices[ids[k % count + 1]]
						angles[k] = cornerAngle(p, v, q)
						-- вогнутый угол (> 180) не должен укорачивать рамку
						if (v - p):Cross(q - v):Dot(normal) < -1e-9 then angles[k] = 2 * math.pi - angles[k] end
					end
					for k = 1, count do
						local nk = k % count + 1
						local i, j = ids[k], ids[nk]
						local key = edgeKey(i, j)
						if not edges[key] then
							edges[key] = { i = math.min(i, j), j = math.max(i, j), faces = {} }
							table.insert(order, edges[key])
						end
						local dir = (vertices[j] - vertices[i]).Unit
						table.insert(edges[key].faces, {
							tri = triIds and triIds[faceIndex] or nil,
							mate = {
								[i] = edgeKey(ids[(k - 2) % count + 1], i),
								[j] = edgeKey(j, ids[nk % count + 1]),
							},
							plane = planes[faceIndex],
							angles = { [i] = angles[k], [j] = angles[nk] },
							n = normal,
							m = normal:Cross(dir).Unit,
							weight = (angles[k] + angles[nk]) / 2,
						})
					end
				end
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
		local reach, sorted = {}, {}
		for index, edge in ipairs(order) do
			sorted[index] = { edge = edge, index = index, len = (vertices[edge.j] - vertices[edge.i]).Magnitude }
		end
		table.sort(sorted, function(p, q)
			if math.abs(p.len - q.len) > 1e-6 then return p.len > q.len end
			return p.index < q.index
		end)
		for _, item in ipairs(sorted) do
			local edge = item.edge
			local key = edgeKey(edge.i, edge.j)
			reach[key] = {}
			for _, v in ipairs({ edge.i, edge.j }) do
				local free = true
				for _, f in ipairs(edge.faces) do
					local angle = f.angles[v]
					local mate = reach[f.mate[v]]
					if angle and angle < math.pi / 2 - 1e-3 and mate and mate[v] then free = false end
				end
				reach[key][v] = free
			end
		end
		local half = thick / 2
		for _, edge in ipairs(order) do
			local p1, p2 = vertices[edge.i], vertices[edge.j]
			local length = (p2 - p1).Magnitude
			if length >= MIN_BLOCK_SIZE then
				local dir = (p2 - p1) / length
				local f1, f2 = edge.faces[1], edge.faces[2]
				local weighted = Vector3.zero
				for _, f in ipairs(edge.faces) do weighted += f.n * f.weight end
				if weighted.Magnitude < 1e-6 then weighted = f1.n end
				weighted = (weighted - dir * weighted:Dot(dir)).Unit
				local X, Y, alpha = f1.m, -weighted, half
				if #edge.faces == 1 then
					Y = -f1.n
				elseif #edge.faces == 2 then
					local cosT = math.clamp(f1.m:Dot(f2.m), -1, 1)
					local rest = f2.m - f1.m * cosT
					if rest.Magnitude > 0.02 then
						Y = rest.Unit
						if Y:Dot(f1.n) > 0 then
							Y = -f1.n
						else
							local sinT = math.sqrt(1 - cosT * cosT)
							alpha = half * (sinT + math.abs(cosT) + cosT) / sinT
							alpha = math.min(alpha, thick * 4)
						end
					elseif cosT < 0 then
						alpha = 0
					end
				end
				X = (X - Y * X:Dot(Y)).Unit
				local reached = reach[edgeKey(edge.i, edge.j)]
				local function setback(v)
					if reached[v] then return 0 end
					local far = thick * EDGE_GAP
					for _, f in ipairs(edge.faces) do
						local angle = f.angles[v]
						if angle and angle > 1e-3 and angle < math.pi / 2 then
							far = math.max(far, (math.abs(alpha) + half) / math.tan(angle))
						end
					end
					return far
				end
				local t1, t2, width = setback(edge.i), setback(edge.j), thick
				if t1 + t2 > length * 0.8 then
					local k = length * 0.8 / (t1 + t2)
					t1, t2, width, alpha = t1 * k, t2 * k, math.max(MIN_BLOCK_SIZE, thick * k), alpha * k
				end
				local size = math.max(MIN_BLOCK_SIZE, length - t1 - t2)
				local center = (p1 + p2) / 2 + dir * ((t1 - t2) / 2) + X * alpha + Y * half
				local side = dir:Cross(Y).Unit
				if fromSolid then center -= Y * EDGE_LIFT end
				table.insert(records, {
					cf = CFrame.fromMatrix(center, side, Y, side:Cross(Y)),
					size = Vector3.new(width, thick, size),
					group = newGroup(),
					plane = f1.plane,
					tri = f1.tri or (not fromSolid and Geo.newTri()) or nil,
				})
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
		return reach
	end
	function Geo.findPlanes(vertices, faces, newPlane)
		local remap = weld(vertices)
		local parent, normals, byEdge = {}, {}, {}
		local function find(i)
			while parent[i] ~= i do
				parent[i] = parent[parent[i]]
				i = parent[i]
			end
			return i
		end
		for fi, face in ipairs(faces) do
			parent[fi] = fi
			local normal = Vector3.zero
			for k = 1, #face do
				normal += vertices[face[k]]:Cross(vertices[face[k % #face + 1]])
			end
			normals[fi] = normal.Magnitude > 1e-9 and normal.Unit or Vector3.zero
			for k = 1, #face do
				local key = edgeKey(remap[face[k]], remap[face[k % #face + 1]])
				local list = byEdge[key]
				if not list then
					byEdge[key] = { fi }
				else
					for _, other in ipairs(list) do
						if normals[fi]:Dot(normals[other]) > 0.999 then parent[find(fi)] = find(other) end
					end
					table.insert(list, fi)
				end
			end
			if fi % 50 == 0 then breathe() end
		end
		local ids, result = {}, {}
		for fi = 1, #faces do
			local root = find(fi)
			ids[root] = ids[root] or newPlane()
			result[fi] = ids[root]
		end
		return result
	end
	function Geo.wire(vertices, faces, thick, records, newGroup, seen)
		local remap = weld(vertices)
		local counter = 0
		for faceIndex, face in ipairs(faces) do
			for k = 1, #face do
				local i, j = remap[face[k]], remap[face[k % #face + 1]]
				local key = edgeKey(i, j)
				local a, b = vertices[i], vertices[j]
				if not seen[key] and (b - a).Magnitude >= MIN_BLOCK_SIZE then
					seen[key] = true
					table.insert(records, {
						cf = CFrame.lookAt((a + b) / 2, b),
						size = Vector3.new(thick, thick, (b - a).Magnitude),
						group = newGroup(),
						plane = Geo.planes[faceIndex],
					})
				end
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
	end
	function Geo.face(vertices, faces, thick, records, newGroup)
		local counter = 0
		for faceIndex, face in ipairs(faces) do
			local group = newGroup()
			for j = 2, #face - 1 do
				local p = { vertices[face[1]], vertices[face[j]], vertices[face[j + 1]] }
				local best = nil
				for i = 1, 3 do
					local p1, p2, p3 = p[i], p[i % 3 + 1], p[(i + 1) % 3 + 1]
					local e = p2 - p1
					local cr = e:Cross(p3 - p1)
					if e.Magnitude > 1e-4 and cr.Magnitude > 1e-6 then
						local X, Z = e.Unit, cr.Unit
						local Y = Z:Cross(X)
						local x3 = (p3 - p1):Dot(X)
						local x0, x1 = math.min(0, x3), math.max(e.Magnitude, x3)
						local h = (p3 - p1):Dot(Y)
						local area = (x1 - x0) * h
						if not best or area < best.area then
							best = {
								area = area,
								cf = CFrame.fromMatrix(p1 + X * ((x0 + x1) / 2) + Y * (h / 2), X, Y, Z),
								size = Vector3.new(math.max(MIN_BLOCK_SIZE, x1 - x0), math.max(MIN_BLOCK_SIZE, h), thick),
							}
						end
					end
				end
				if best then
					table.insert(records, { cf = best.cf, size = best.size, group = group, plane = Geo.planes[faceIndex], tri = Geo.newTri() })
				end
			end
			counter += 1
			if counter % 50 == 0 then breathe() end
		end
	end
end
if CoreGui:FindFirstChild("BABFT_ObjUltra") then
	CoreGui.BABFT_ObjUltra:Destroy()
end
local Neon = {
	bg = Color3.fromRGB(10, 10, 18),
	panel = Color3.fromRGB(17, 18, 31),
	panel2 = Color3.fromRGB(24, 25, 44),
	dark = Color3.fromRGB(14, 15, 26),
	input = Color3.fromRGB(25, 26, 43),
	purple = Color3.fromRGB(130, 75, 255),
	blue = Color3.fromRGB(45, 130, 255),
	green = Color3.fromRGB(40, 220, 145),
	white = Color3.fromRGB(235, 235, 250),
	muted = Color3.fromRGB(135, 140, 165),
	stroke = Color3.fromRGB(65, 60, 105),
	soft = Color3.fromRGB(65, 90, 155),
	deep = Color3.fromRGB(45, 65, 115),
	violet = Color3.fromRGB(95, 60, 140),
	ok = Color3.fromRGB(35, 105, 75),
	danger = Color3.fromRGB(105, 38, 65),
	track = Color3.fromRGB(40, 42, 65),
}
function new(class, props, parent)
	local o = Instance.new(class)
	for k, v in pairs(props) do o[k] = v end
	o.Parent = parent
	return o
end
function corner(o, r)
	new("UICorner", { CornerRadius = UDim.new(0, r or 8) }, o)
end
function outline(o)
	new("UIStroke", { Color = Neon.stroke, Transparency = 0.25, Thickness = 1 }, o)
end
function frame(parent, pos, size, color)
	local f = new("Frame", { Position = pos, Size = size, BackgroundColor3 = color or Neon.panel, BorderSizePixel = 0 }, parent)
	corner(f, 6)
	outline(f)
	return f
end
function label(parent, text, pos, size, textSize, color)
	return new("TextLabel", {
		BackgroundTransparency = 1, Position = pos, Size = size, Text = text,
		TextColor3 = color or Neon.white, Font = Enum.Font.GothamBold, TextSize = textSize or 9,
		TextXAlignment = Enum.TextXAlignment.Left,
	}, parent)
end
function button(parent, text, pos, size, color, onClick)
	local b = new("TextButton", {
		Text = text, Position = pos, Size = size, BackgroundColor3 = color or Neon.panel2,
		TextColor3 = Neon.white, Font = Enum.Font.GothamBold, TextSize = 8, BorderSizePixel = 0,
	}, parent)
	corner(b, 6)
	local press = new("UIScale", {}, b)
	local hovered = false
	local function zoom(v, time, style)
		if Neon.anim == false then v = 1 end
		TweenService:Create(press, TweenInfo.new(time or 0.18, style or Enum.EasingStyle.Quint, Enum.EasingDirection.Out), { Scale = v }):Play()
	end
	b.MouseButton1Down:Connect(function() zoom(0.94, 0.1) end)
	b.MouseButton1Up:Connect(function() zoom(hovered and 1.03 or 1, 0.35, Enum.EasingStyle.Back) end)
	b.MouseEnter:Connect(function() hovered = true zoom(1.03) end)
	b.MouseLeave:Connect(function() hovered = false zoom(1, 0.25) end)
	b.InputBegan:Connect(function(i)
		if Neon.anim == false or b.Text == "" or not isPointer(i) then return end
		b.ClipsDescendants = true
		local x, y = i.Position.X - b.AbsolutePosition.X, i.Position.Y - b.AbsolutePosition.Y
		local ripple = new("Frame", {
			AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(0, 0),
			BackgroundColor3 = Color3.new(1, 1, 1), BackgroundTransparency = 0.7, BorderSizePixel = 0, ZIndex = b.ZIndex,
		}, b)
		new("UICorner", { CornerRadius = UDim.new(1, 0) }, ripple)
		local reach = math.max(b.AbsoluteSize.X, b.AbsoluteSize.Y) * 2.2
		local info = TweenInfo.new(0.5, Enum.EasingStyle.Quart, Enum.EasingDirection.Out)
		TweenService:Create(ripple, info, { Size = UDim2.fromOffset(reach, reach), BackgroundTransparency = 1 }):Play()
		task.delay(0.55, function() ripple:Destroy() end)
	end)
	if onClick then b.MouseButton1Click:Connect(onClick) end
	return b
end
function input(parent, pos, size, default, placeholder)
	local t = new("TextBox", {
		Position = pos, Size = size, Text = default, PlaceholderText = placeholder,
		BackgroundColor3 = Neon.input, TextColor3 = Neon.white, PlaceholderColor3 = Neon.muted,
		Font = Enum.Font.Gotham, TextSize = 8, BorderSizePixel = 0, ClearTextOnFocus = false,
	}, parent)
	corner(t, 6)
	return t
end
function scroller(parent, pos, size)
	local s = new("ScrollingFrame", {
		Position = pos, Size = size, BackgroundColor3 = Neon.dark, BorderSizePixel = 0,
		ScrollBarThickness = 3, CanvasSize = UDim2.new(0, 0, 0, 0),
	}, parent)
	local layout = new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }, s)
	layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
		s.CanvasSize = UDim2.new(0, 0, 0, layout.AbsoluteContentSize.Y + 4)
	end)
	return s
end
function isPointer(i)
	return i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch
end
function slider(parent, text, y, minValue, maxValue, initial, onChange)
	label(parent, text, UDim2.fromOffset(8, y), UDim2.fromOffset(50, 16), 8)
	local left = 24
	if #text > 1 then left = 60 end
	local track = frame(parent, UDim2.fromOffset(left, y + 5), UDim2.new(1, -(left + 36), 0, 6), Neon.track)
	local fill = frame(track, UDim2.fromOffset(0, 0), UDim2.new(0, 0, 1, 0), Neon.purple)
	local handle = button(track, "", UDim2.fromOffset(0, 0), UDim2.fromOffset(12, 12), Neon.white)
	local valueLabel = label(parent, "", UDim2.new(1, -32, 0, y), UDim2.fromOffset(26, 16), 8)
	valueLabel.TextXAlignment = Enum.TextXAlignment.Right
	local value, dragging = initial, false
	local function set(v)
		value = math.clamp(math.floor(v + 0.5), minValue, maxValue)
		local rel = (value - minValue) / (maxValue - minValue)
		fill.Size = UDim2.new(rel, 0, 1, 0)
		handle.Position = UDim2.new(rel, -6, 0.5, -6)
		valueLabel.Text = tostring(value)
	end
	local function fromX(x)
		local rel = math.clamp((x - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
		set(minValue + rel * (maxValue - minValue))
		onChange(value)
	end
	local function began(i)
		if isPointer(i) then dragging = true fromX(i.Position.X) end
	end
	handle.InputBegan:Connect(began)
	track.InputBegan:Connect(began)
	connect(UserInputService.InputChanged, function(i)
		if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
			fromX(i.Position.X)
		end
	end)
	connect(UserInputService.InputEnded, function(i)
		if isPointer(i) then dragging = false end
	end)
	set(initial)
	return { set = set, get = function() return value end }
end
local Mode = "Solid"
local ColorMode = "Static"
local Color1 = Color3.fromRGB(34, 111, 37)
local Color2 = Color3.fromRGB(186, 197, 207)
local materials = {
	"PlasticBlock", "GlassBlock", "MetalBlock", "WoodBlock", "NeonBlock", "FabricBlock",
	"GraniteBlock", "MarbleBlock", "SlateBlock", "BrickBlock", "CobblestoneBlock",
	"GrassBlock", "IceBlock", "SandBlock", "ConcreteBlock", "CorrodedMetalBlock", "PebbleBlock",
}
local defaultMaterial = "MetalBlock"
local selectedFile = nil
local Look = { alpha = 0, stops = nil, dir = "Y" }
local model = nil
local previewFolder = nil
local respawn
local previewOrigin = Vector3.zero
local previewOffset = Vector3.zero
local previewRotation = CFrame.identity
local selected = {}
local ScreenGui = new("ScreenGui", { Name = "BABFT_ObjUltra", DisplayOrder = 999, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, CoreGui)
local Main = frame(ScreenGui, UDim2.fromScale(0.5, 0.5), UDim2.fromOffset(760, 520), Neon.bg)
Main.AnchorPoint = Vector2.new(0.5, 0.5)
Main.Active = true
Main.Draggable = true
local uiScale = new("UIScale", {}, Main)
local Header = frame(Main, UDim2.fromOffset(8, 8), UDim2.new(1, -16, 0, 40))
label(Header, "♛", UDim2.fromOffset(10, 0), UDim2.fromOffset(28, 40), 18, Neon.purple)
label(Header, "BALKON CONVERTER ++", UDim2.fromOffset(38, 3), UDim2.fromOffset(280, 18), 12)
label(Header, "Build a Boat for Treasure • OBJ Import System", UDim2.fromOffset(39, 21), UDim2.fromOffset(300, 12), 7, Neon.muted)
local StatsFrame = new("Frame", { Position = UDim2.fromOffset(8, 54), Size = UDim2.new(1, -16, 0, 34), BackgroundTransparency = 1 }, Main)
function stat(x, title, accent)
	local f = frame(StatsFrame, UDim2.new(x, 0, 0, 0), UDim2.new(1/4, -5, 1, 0))
	label(f, title, UDim2.fromOffset(7, 2), UDim2.new(1, -14, 0, 10), 7, Neon.muted)
	return label(f, "0", UDim2.fromOffset(7, 13), UDim2.new(1, -14, 0, 17), 11, accent)
end
local StatBlocks = stat(0, "BLOCK COUNT", Neon.blue)
local StatObjects = stat(1/4, "OBJECTS", Neon.purple)
local StatPolygons = stat(2/4, "POLYGONS", Neon.green)
local StatTriangles = stat(3/4, "TRIANGLES", Neon.green)
local Left = new("ScrollingFrame", {
	Position = UDim2.fromOffset(8, 94), Size = UDim2.fromOffset(245, 418), BackgroundColor3 = Neon.panel,
	BorderSizePixel = 0, ScrollBarThickness = 3, CanvasSize = UDim2.fromOffset(0, 646),
}, Main)
corner(Left, 8)
local Right = frame(Main, UDim2.fromOffset(259, 94), UDim2.new(1, -267, 0, 418))
local Build = frame(Right, UDim2.fromOffset(8, 166), UDim2.new(1, -16, 0, 88))
label(Build, "7. BUILD", UDim2.fromOffset(8, 4), UDim2.fromOffset(80, 12))
local Status = label(Build, "Ready", UDim2.fromOffset(10, 18), UDim2.new(1, -20, 0, 14), 8, Neon.green)
local ProgressBG = frame(Build, UDim2.fromOffset(10, 34), UDim2.new(1, -20, 0, 3), Neon.track)
local ProgressBar = frame(ProgressBG, UDim2.fromOffset(0, 0), UDim2.new(0, 0, 1, 0), Neon.purple)
function progress(x)
	TweenService:Create(ProgressBar, TweenInfo.new(0.25, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
		{ Size = UDim2.new(math.clamp(x, 0, 1), 0, 1, 0) }):Play()
end
function updateStats()
	local blocks, objects = 0, 0
	if model then
		objects = #model.objects
		for _, object in ipairs(model.objects) do
			if not object.hidden then blocks += #object.records end
		end
	end
	StatBlocks.Text = tostring(blocks)
	StatObjects.Text = tostring(objects)
	StatPolygons.Text = tostring(model and model.polygons or 0)
	StatTriangles.Text = tostring(model and model.triangles or 0)
end
function alphaFor(record)
	return (record.owner and record.owner.transparency or Look.alpha) / 100
end
function gradientAt(alpha)
	local stops = Look.stops
	if not stops then return Color1:Lerp(Color2, alpha) end
	local x = alpha * (#stops - 1)
	local i = math.min(math.floor(x) + 1, #stops - 1)
	return stops[i]:Lerp(stops[i + 1], x - (i - 1))
end
Look.undo, Look.redo = {}, {}
function Look.snapshot()
	local state = { model = model, offset = previewOffset, rotation = previewRotation, objects = {} }
	for i, object in ipairs(model.objects) do
		state.objects[i] = { object = object, color = object.color, transparency = object.transparency,
			hidden = object.hidden, material = object.material }
	end
	return state
end
function Look.push()
	if not model then return end
	table.insert(Look.undo, Look.snapshot())
	if #Look.undo > 50 then table.remove(Look.undo, 1) end
	table.clear(Look.redo)
end
function colorFor(record)
	if record.owner and record.owner.color then return record.owner.color end
	if ColorMode == "Rainbow" then
		if record.tri then return Color3.fromHSV((record.tri * 0.618034) % 1, 0.8, 1) end
		return model.groupColors[record.group]
	elseif ColorMode == "Multi" then
		return Color3.fromHSV((record.index * 0.618034) % 1, 0.75, 1)
	elseif ColorMode == "Gradient" then
		local alpha = 0.5
		local pos = record.cf.Position
		if Look.dir == "RADIAL" then
			local radius = (model.high - model.low).Magnitude / 2
			if radius > 1e-4 then alpha = math.clamp((pos - model.pivot).Magnitude / radius, 0, 1) end
		else
			local range = model.high[Look.dir] - model.low[Look.dir]
			if range > 1e-4 then alpha = math.clamp((pos[Look.dir] - model.low[Look.dir]) / range, 0, 1) end
		end
		return gradientAt(alpha)
	end
	return Color1
end
function worldCF(record)
	local shift = previewOrigin + previewOffset
	return CFrame.new(shift + model.pivot) * previewRotation * CFrame.new(-model.pivot) * record.cf
end
local recoloring, recolorAgain = false, false
function recolor()
	if recoloring then recolorAgain = true return end
	if not model or not previewFolder then return end
	recoloring = true
	task.spawn(function()
		repeat
			recolorAgain = false
			local target = model
			local started = os.clock()
			for _, object in ipairs(target.objects) do
				for i, part in ipairs(object.parts) do
					if model ~= target then break end
					if part and part.Parent then
						part.Color = colorFor(object.records[i])
						part.Transparency = alphaFor(object.records[i])
					end
					if os.clock() - started > FRAME_BUDGET then
						RunService.Heartbeat:Wait()
						started = os.clock()
					end
				end
			end
		until not recolorAgain
		recoloring = false
	end)
end
local FileMenu, MaterialMenu
function heading(text, y)
	label(Left, text, UDim2.fromOffset(8, y), UDim2.new(1, -16, 0, 15))
end
function menuItem(menu, text, onClick)
	local b = button(menu, text, UDim2.fromOffset(0, 0), UDim2.new(1, -4, 0, 18), Neon.panel2, onClick)
	b.ZIndex = 1001
	return b
end
function clearMenu(menu)
	for _, c in ipairs(menu:GetChildren()) do
		if c:IsA("TextButton") then c:Destroy() end
	end
end
heading("1. IMPORT", 4)
local FileBtn
FileBtn = button(Left, "SELECT OBJ FILE", UDim2.fromOffset(8, 21), UDim2.new(1, -16, 0, 22), Neon.purple, function()
	MaterialMenu.Visible = false
	FileMenu.Visible = not FileMenu.Visible
	if not FileMenu.Visible then return end
	clearMenu(FileMenu)
	if not listfiles or not isfile then menuItem(FileMenu, "File browsing unavailable") return end
	local ok, files = pcall(listfiles, "")
	if not ok or type(files) ~= "table" then menuItem(FileMenu, "Cannot read files") return end
	table.sort(files)
	local found = 0
	for _, path in ipairs(files) do
		if type(path) == "string" and path:lower():match("%.obj$") and isfile(path) then
			found += 1
			local name = path:match("[^/\\]+$") or path
			menuItem(FileMenu, name, function()
				selectedFile = path
				FileBtn.Text = name
				FileMenu.Visible = false
			end)
		end
	end
	if found == 0 then menuItem(FileMenu, "No OBJ files found") end
end)
heading("2. FORMAT", 48)
local modeButtons = {}
function refreshModes()
	for key, b in pairs(modeButtons) do
		b.BackgroundColor3 = key == Mode and Neon.purple or Neon.panel2
	end
end
for i, key in ipairs({ "Wire", "Face", "Solid", "Edges" }) do
	modeButtons[key] = button(Left, key:upper(), UDim2.new((i - 1) * 0.25, 6, 0, 65), UDim2.new(0.25, -8, 0, 20), nil, function()
		Mode = key
		refreshModes()
	end)
end
refreshModes()
local ScaleInput = input(Left, UDim2.fromOffset(8, 89), UDim2.new(0.5, -11, 0, 18), "1", "Scale")
local ThickInput = input(Left, UDim2.new(0.5, 3, 0, 89), UDim2.new(0.5, -11, 0, 18), "0.2", "Thick")
heading("3. MATERIAL", 130)
local MaterialBtn
MaterialBtn = button(Left, "MATERIAL: " .. defaultMaterial, UDim2.fromOffset(8, 147), UDim2.new(1, -16, 0, 20), nil, function()
	FileMenu.Visible = false
	MaterialMenu.Visible = not MaterialMenu.Visible
	if not MaterialMenu.Visible then return end
	clearMenu(MaterialMenu)
	for _, material in ipairs(materials) do
		menuItem(MaterialMenu, material, function()
			Look.push()
			defaultMaterial = material
			MaterialBtn.Text = "MATERIAL: " .. material
			if model then
				for _, object in ipairs(model.objects) do object.material = material end
			end
			MaterialMenu.Visible = false
			respawn()
		end)
	end
end)
heading("4. COLOR MODE", 171)
local colorButtons = {}
local sliders1, sliders2 = {}, {}
local previewGradient, colorInfo
function refreshColorUI()
	for key, b in pairs(colorButtons) do
		b.BackgroundColor3 = key == ColorMode and Neon.purple or Neon.panel2
	end
	local second = ColorMode == "Gradient" and Color2 or Color1
	if ColorMode == "Gradient" and Look.stops then
		local points = {}
		for i, c in ipairs(Look.stops) do
			points[i] = ColorSequenceKeypoint.new((i - 1) / (#Look.stops - 1), c)
		end
		previewGradient.Color = ColorSequence.new(points)
	else
		previewGradient.Color = ColorSequence.new(Color1, second)
	end
	local r, g, b = math.floor(Color1.R * 255 + 0.5), math.floor(Color1.G * 255 + 0.5), math.floor(Color1.B * 255 + 0.5)
	colorInfo.Text = string.format("Current: RGB(%d,%d,%d) %s", r, g, b,
		string.format("#%02X%02X%02X", r, g, b))
	recolor()
end
function setColors(c1, c2)
	Color1, Color2 = c1, c2
	sliders1[1].set(c1.R * 255) sliders1[2].set(c1.G * 255) sliders1[3].set(c1.B * 255)
	sliders2[1].set(c2.R * 255) sliders2[2].set(c2.G * 255) sliders2[3].set(c2.B * 255)
end
for i, key in ipairs({ "Static", "Gradient", "Random", "Rainbow", "Multi" }) do
	colorButtons[key] = button(Left, key, UDim2.new((i - 1) * 0.2, 4, 0, 187), UDim2.new(0.2, -6, 0, 20), nil, function()
		ColorMode = key
		if key == "Random" then
			Look.stops = nil
			setColors(Color3.fromRGB(math.random(0, 255), math.random(0, 255), math.random(0, 255)),
				Color3.fromRGB(math.random(0, 255), math.random(0, 255), math.random(0, 255)))
		end
		refreshColorUI()
	end)
end
function colorPanel(title, y, initial, list, apply)
	local panel = frame(Left, UDim2.fromOffset(8, y), UDim2.new(1, -16, 0, 66), Neon.dark)
	label(panel, title, UDim2.fromOffset(6, 3), UDim2.fromOffset(120, 12), 7, Neon.muted)
	local values = { initial.R * 255, initial.G * 255, initial.B * 255 }
	for i, name in ipairs({ "R", "G", "B" }) do
		list[i] = slider(panel, name, 16 + (i - 1) * 17, 0, 255, values[i], function()
			apply(Color3.fromRGB(list[1].get(), list[2].get(), list[3].get()))
			Look.stops = nil
			refreshColorUI()
		end)
	end
end
colorPanel("COLOR 1 (START)", 211, Color1, sliders1, function(c) Color1 = c end)
colorPanel("COLOR 2 (END)", 281, Color2, sliders2, function(c) Color2 = c end)
local bar = frame(Left, UDim2.fromOffset(8, 353), UDim2.new(1, -16, 0, 9), Color3.new(1, 1, 1))
previewGradient = new("UIGradient", {}, bar)
colorInfo = label(Left, "", UDim2.fromOffset(8, 366), UDim2.new(1, -16, 0, 14), 7, Neon.muted)
local presets = frame(Left, UDim2.fromOffset(8, 384), UDim2.new(1, -16, 0, 58), Neon.dark)
label(presets, "PRESETS", UDim2.fromOffset(6, 2), UDim2.fromOffset(80, 12), 7, Neon.muted)
local presetColors = {
	{ Color3.fromRGB(255, 0, 0), Color3.fromRGB(0, 0, 255) },
	{ Color3.fromRGB(0, 255, 0), Color3.fromRGB(255, 255, 0) },
	{ Color3.fromRGB(255, 165, 0), Color3.fromRGB(128, 0, 128) },
	{ Color3.fromRGB(0, 255, 255), Color3.fromRGB(255, 0, 255) },
	{ Color3.fromRGB(0, 0, 0), Color3.fromRGB(255, 255, 255) },
	{ Color3.fromRGB(255, 255, 255), Color3.fromRGB(0, 0, 0) },
	{ Color3.fromRGB(34, 111, 37), Color3.fromRGB(186, 197, 207) },
	{ Color3.fromRGB(255, 69, 0), Color3.fromRGB(75, 0, 130) },
}
for i, pair in ipairs(presetColors) do
	local col, row = (i - 1) % 4, math.floor((i - 1) / 4)
	local b = button(presets, "", UDim2.fromOffset(6 + col * 54, 16 + row * 20), UDim2.fromOffset(48, 17), Color3.new(1, 1, 1), function()
		ColorMode = "Gradient"
		Look.stops = nil
		setColors(pair[1], pair[2])
		refreshColorUI()
	end)
	new("UIGradient", { Color = ColorSequence.new(pair[1], pair[2]) }, b)
end
do
	local panel = frame(Left, UDim2.fromOffset(8, 448), UDim2.new(1, -16, 0, 24), Neon.dark)
	slider(panel, "ALPHA %", 4, 0, 100, 0, function(v)
		Look.alpha = v
		recolor()
	end)
	local multi = frame(Left, UDim2.fromOffset(8, 476), UDim2.new(1, -16, 0, 58), Neon.dark)
	label(multi, "MULTI GRADIENTS", UDim2.fromOffset(6, 2), UDim2.fromOffset(120, 12), 7, Neon.muted)
	local rgb = Color3.fromRGB
	local list = {
		{ rgb(255, 0, 0), rgb(255, 165, 0), rgb(255, 255, 0), rgb(0, 200, 0), rgb(0, 120, 255), rgb(150, 0, 255) },
		{ rgb(40, 0, 0), rgb(200, 20, 0), rgb(255, 140, 0), rgb(255, 240, 120) },
		{ rgb(0, 10, 60), rgb(0, 90, 180), rgb(0, 200, 210), rgb(220, 255, 250) },
		{ rgb(40, 20, 90), rgb(150, 40, 140), rgb(255, 90, 90), rgb(255, 200, 90) },
		{ rgb(50, 30, 15), rgb(30, 110, 40), rgb(120, 190, 70), rgb(240, 240, 240) },
		{ rgb(0, 20, 40), rgb(0, 255, 150), rgb(60, 160, 255), rgb(170, 70, 255) },
		{ rgb(255, 120, 180), rgb(255, 240, 250), rgb(110, 210, 255) },
		{ rgb(20, 20, 25), rgb(110, 115, 130), rgb(240, 240, 250), rgb(90, 95, 110) },
	}
	for i, stops in ipairs(list) do
		local col, row = (i - 1) % 4, math.floor((i - 1) / 4)
		local b = button(multi, "", UDim2.fromOffset(6 + col * 54, 16 + row * 20), UDim2.fromOffset(48, 17), Color3.new(1, 1, 1), function()
			ColorMode = "Gradient"
			setColors(stops[1], stops[#stops])
			Look.stops = stops
			refreshColorUI()
		end)
		local points = {}
		for k, c in ipairs(stops) do
			points[k] = ColorSequenceKeypoint.new((k - 1) / (#stops - 1), c)
		end
		new("UIGradient", { Color = ColorSequence.new(points) }, b)
	end
end
do
	local names = { Y = "BOTTOM → TOP (Y)", X = "LEFT → RIGHT (X)", Z = "FRONT → BACK (Z)", RADIAL = "CENTER → OUT" }
	local nextDir = { Y = "X", X = "Z", Z = "RADIAL", RADIAL = "Y" }
	local b
	b = button(Left, "DIRECTION: " .. names[Look.dir], UDim2.fromOffset(8, 538), UDim2.new(1, -16, 0, 22), nil, function()
		Look.dir = nextDir[Look.dir]
		b.Text = "DIRECTION: " .. names[Look.dir]
		recolor()
	end)
end
do
	local panel = frame(Left, UDim2.fromOffset(8, 564), UDim2.new(1, -16, 0, 78), Neon.dark)
	local function field(text, x, y, default, hint)
		label(panel, text, UDim2.fromOffset(x, y), UDim2.fromOffset(34, 18), 7, Neon.muted)
		return input(panel, UDim2.fromOffset(x + 34, y), UDim2.fromOffset(38, 18), default, hint)
	end
	Look.detailBox = field("DETAIL%", 6, 4, "100", "%")
	Look.limitBox = field("LIMIT", 82, 4, "", "off")
	Look.sx = field("SIZE X", 6, 28, "1", "X")
	Look.sy = field("Y", 82, 28, "1", "Y")
	Look.sz = field("Z", 158, 28, "1", "Z")
	for i, axis in ipairs({ "x", "y", "z" }) do
		local b
		b = button(panel, "MIRROR " .. axis:upper(), UDim2.fromOffset(6 + (i - 1) * 74, 54), UDim2.fromOffset(68, 18), nil, function()
			Look["m" .. axis] = not Look["m" .. axis]
			b.BackgroundColor3 = Look["m" .. axis] and Neon.purple or Neon.panel2
			Status.Text = "Press PREVIEW to apply"
		end)
	end
end
FileMenu = scroller(Left, UDim2.fromOffset(8, 45), UDim2.new(1, -16, 0, 100))
FileMenu.Visible, FileMenu.ZIndex = false, 1000
MaterialMenu = scroller(Left, UDim2.fromOffset(8, 209), UDim2.new(1, -16, 0, 110))
MaterialMenu.Visible, MaterialMenu.ZIndex = false, 1000
do
	local RAW = "https://raw.githubusercontent.com/"
	local catalog = {}
	for _, name in ipairs({ "cow", "suzanne", "alligator", "teapot", "stanford-bunny", "fandisk", "beetle",
		"beetle-alt", "homer", "cheburashka", "woody", "spot", "rocker-arm" }) do
		table.insert(catalog, { name = name, url = RAW .. "alecjacobson/common-3d-test-models/HEAD/data/" .. name .. ".obj" })
	end
	for _, path in ipairs({ "tree.obj", "male02/male02.obj", "female02/female02.obj", "walt/WaltHead.obj" }) do
		table.insert(catalog, { name = path:match("([^/]+)%.obj$"), url = RAW .. "mrdoob/three.js/HEAD/examples/models/obj/" .. path })
	end
	local panel = frame(Left, UDim2.fromOffset(8, 45), UDim2.new(1, -16, 0, 220), Neon.dark)
	panel.Visible, panel.ZIndex = false, 1100
	local query = input(panel, UDim2.fromOffset(4, 4), UDim2.new(1, -52, 0, 20), "", "name / owner/repo / URL")
	local results = scroller(panel, UDim2.fromOffset(4, 28), UDim2.new(1, -8, 1, -32))
	local function choose(path)
		selectedFile = path
		FileBtn.Text = path
		panel.Visible = false
	end
	local function download(name, url)
		if not writefile then Status.Text = "File functions unavailable!" return end
		Status.Text = "Downloading " .. name .. "..."
		task.spawn(function()
			local ok, data = pcall(function() return game:HttpGet(url) end)
			if not ok or type(data) ~= "string" or not ("\n" .. data):find("\nv ") then
				Status.Text = "Download failed or not an OBJ file"
				return
			end
			local file = name:gsub("[^%w%-_]", "_") .. ".obj"
			writefile(file, data)
			choose(file)
			Status.Text = "Downloaded: " .. file
		end)
	end
	local function search()
		clearMenu(results)
		local text = query.Text:gsub("^%s+", ""):gsub("%s+$", "")
		if text:match("^https?://") then
			download(text:match("([^/?]+)%.obj") or "model", text)
			return
		end
		local repo = text:match("^[%w%-_%.]+/[%w%-_%.]+$")
		if repo then
			menuItem(results, "Searching " .. repo .. "...")
			task.spawn(function()
				local ok, data = pcall(function()
					return HttpService:JSONDecode(game:HttpGet("https://api.github.com/repos/" .. repo .. "/git/trees/HEAD?recursive=1"))
				end)
				clearMenu(results)
				if not ok or not data.tree then
					menuItem(results, "Repo not found or GitHub limit, try later")
					return
				end
				local found = 0
				for _, item in ipairs(data.tree) do
					if item.path:lower():match("%.obj$") and (item.size or 0) < 3000000 and found < 60 then
						found += 1
						local name = item.path:match("([^/]+)%.[^.]+$")
						local encoded = item.path:gsub(" ", "%%20")
						menuItem(results, string.format("%s (%d KB)", name, item.size // 1024), function()
							download(name, RAW .. repo .. "/HEAD/" .. encoded)
						end)
					end
				end
				if found == 0 then menuItem(results, "No OBJ files in this repo") end
			end)
			return
		end
		local lower, found = text:lower(), 0
		if listfiles then
			local ok, files = pcall(listfiles, "")
			for _, path in ipairs(ok and files or {}) do
				local name = path:match("[^/\\]+$") or path
				if name:lower():match("%.obj$") and name:lower():find(lower, 1, true) then
					found += 1
					menuItem(results, "[FILE] " .. name, function() choose(path) end)
				end
			end
		end
		for _, item in ipairs(catalog) do
			if item.name:lower():find(lower, 1, true) then
				found += 1
				menuItem(results, "[WEB] " .. item.name, function() download(item.name, item.url) end)
			end
		end
		if found == 0 then menuItem(results, "Nothing found") end
	end
	query.FocusLost:Connect(search)
	FileBtn.Size = UDim2.new(0.68, -10, 0, 22)
	button(Left, "SEARCH", UDim2.new(0.68, 2, 0, 21), UDim2.new(0.32, -10, 0, 22), Neon.blue, function()
		FileMenu.Visible, MaterialMenu.Visible = false, false
		panel.Visible = not panel.Visible
		if panel.Visible then search() end
	end)
end
refreshColorUI()
label(Right, "6. OBJECT EDITOR", UDim2.fromOffset(8, 4), UDim2.new(1, -16, 0, 14))
label(Right, "Select OBJ sections and assign their block material", UDim2.fromOffset(8, 19), UDim2.new(1, -16, 0, 11), 7, Neon.muted)
local Editor = frame(Right, UDim2.fromOffset(8, 34), UDim2.new(1, -16, 0, 126), Neon.panel2)
local ObjectList = scroller(Editor, UDim2.fromOffset(5, 5), UDim2.new(0.5, -8, 1, -32))
local refreshObjects
function showObjects(only)
	if not model or not previewFolder then Status.Text = "Create preview first" return end
	for _, object in ipairs(model.objects) do
		if not only then object.hidden = nil end
		if object.folder then
			object.folder.Parent = (not object.hidden and (not only or only[object])) and previewFolder or nil
		end
	end
	Status.Text = only and "Showing selected objects" or "All parts restored"
	if not only then refreshObjects() updateStats() end
end
local highlights = {}
refreshObjects = function()
	for _, h in ipairs(highlights) do h:Destroy() end
	table.clear(highlights)
	Look.outline = (Look.outline or 0) + 1
	local mine, parts = Look.outline, {}
	for object in pairs(selected) do
		for _, part in ipairs(object.parts) do
			if #parts >= 6000 then break end
			table.insert(parts, part)
		end
	end
	task.spawn(function()
		for i, part in ipairs(parts) do
			if mine ~= Look.outline then return end
			table.insert(highlights, new("SelectionBox", { Adornee = part, LineThickness = 0.01,
				Color3 = Color3.fromRGB(0, 180, 0), SurfaceColor3 = Color3.fromRGB(75, 255, 75),
				SurfaceTransparency = 0.7 }, CoreGui))
			if i % 250 == 0 then task.wait() end
		end
	end)
	for _, c in ipairs(ObjectList:GetChildren()) do
		if c:IsA("Frame") then c:Destroy() end
	end
	if not model then return end
	for index, object in ipairs(model.objects) do
		local row = new("Frame", { Size = UDim2.new(1, -4, 0, 19), BackgroundTransparency = 1, LayoutOrder = index }, ObjectList)
		local mark = (selected[object] and "[✓] " or "[ ] ") .. (object.hidden and "(hidden) " or "")
		button(row, mark .. "[" .. #object.records .. "] " .. object.name, UDim2.fromOffset(0, 0), UDim2.new(1, -38, 1, 0), nil, function()
			selected[object] = not selected[object] or nil
			refreshObjects()
		end).TextTruncate = Enum.TextTruncate.AtEnd
		button(row, "ONLY", UDim2.new(1, -36, 0, 0), UDim2.new(0, 36, 1, 0), Neon.soft, function()
			selected = { [object] = true }
			refreshObjects()
			showObjects(selected)
		end)
	end
end
do
	local armed = 0
	button(Editor, "HIDE / UNHIDE", UDim2.new(0, 5, 0, 103), UDim2.new(0.25, -5, 0, 18), Neon.soft, function()
		if activeJob or not model or not next(selected) then Status.Text = "Select objects first" return end
		Look.push()
		local hide = false
		for object in pairs(selected) do
			if not object.hidden then hide = true end
		end
		for object in pairs(selected) do
			object.hidden = hide or nil
			if object.folder then object.folder.Parent = not hide and previewFolder or nil end
		end
		refreshObjects()
		updateStats()
		Status.Text = hide and "Hidden: not saved to .build" or "Objects visible again"
	end)
	button(Editor, "DELETE OBJ", UDim2.new(0.25, 2, 0, 103), UDim2.new(0.25, -5, 0, 18), Neon.danger, function()
		if activeJob or not model or not next(selected) then Status.Text = "Select objects first" return end
		if os.clock() - armed > 3 then
			armed = os.clock()
			Status.Text = "Press DELETE OBJ again to confirm"
			return
		end
		armed = 0
		Look.push()
		for index = #model.objects, 1, -1 do
			local object = model.objects[index]
			if selected[object] then
				if object.folder then object.folder.Parent = nil end
				model.count -= #object.records
				table.remove(model.objects, index)
			end
		end
		selected = {}
		refreshObjects()
		updateStats()
		Status.Text = "Selected objects deleted"
	end)
end
local partMenu, colorMenu
local partButton
function editorButton(text, y, color, onClick)
	return button(Editor, text, UDim2.new(0.5, 2, 0, y), UDim2.new(0.5, -7, 0, 18), color, onClick)
end
partButton = editorButton("BLOCK FOR SELECTED", 5, Neon.deep, function()
	colorMenu.Visible = false
	partMenu.Visible = not partMenu.Visible
end)
editorButton("COLOR FOR SELECTED", 27, Neon.violet, function()
	partMenu.Visible = false
	colorMenu.Visible = not colorMenu.Visible
end)
editorButton("SHOW SELECTED", 49, Neon.soft, function()
	if not next(selected) then Status.Text = "Select objects first" return end
	showObjects(selected)
end)
editorButton("SHOW ALL PARTS", 71, Neon.ok, function()
	showObjects(nil)
end)
function paintSelected(color)
	colorMenu.Visible = false
	if not next(selected) then Status.Text = "Select objects first" return end
	Look.push()
	for object in pairs(selected) do object.color = color end
	recolor()
	Status.Text = color and "Color applied" or "Color reset"
end
do
	button(Editor, "SET ALPHA", UDim2.new(0.5, 2, 0, 93), UDim2.new(0.25, -5, 0, 18), Neon.deep, function()
		if not next(selected) then Status.Text = "Select objects first" return end
		Look.push()
		for object in pairs(selected) do object.transparency = Look.alpha end
		recolor()
		Status.Text = "Object alpha: " .. Look.alpha .. "% (from ALPHA slider)"
	end)
	button(Editor, "RESET", UDim2.new(0.75, -1, 0, 93), UDim2.new(0.25, -4, 0, 18), nil, function()
		if not next(selected) then Status.Text = "Select objects first" return end
		Look.push()
		for object in pairs(selected) do object.transparency, object.color = nil, nil end
		recolor()
		Status.Text = "Color and alpha reset"
	end)
end
partMenu = scroller(Editor, UDim2.new(0.5, 2, 0, 25), UDim2.new(0.5, -7, 1, -30))
partMenu.Visible, partMenu.ZIndex = false, 1000
for _, material in ipairs(materials) do
	menuItem(partMenu, material, function()
		Look.push()
		for object in pairs(selected) do object.material = material end
		partButton.Text = "BLOCK: " .. material
		partMenu.Visible = false
		respawn()
	end)
end
colorMenu = scroller(Editor, UDim2.new(0.5, 2, 0, 47), UDim2.new(0.5, -7, 1, -52))
colorMenu.Visible, colorMenu.ZIndex = false, 1000
menuItem(colorMenu, "AS COLOR 1 (sliders)", function() paintSelected(Color1) end)
for _, info in ipairs({
	{ "WHITE", 255, 255, 255 }, { "GRAY", 128, 128, 128 }, { "BLACK", 20, 20, 20 },
	{ "RED", 220, 40, 40 }, { "ORANGE", 255, 140, 0 }, { "YELLOW", 255, 220, 0 },
	{ "GREEN", 40, 180, 60 }, { "CYAN", 0, 200, 220 }, { "BLUE", 30, 90, 230 },
	{ "PURPLE", 130, 60, 200 }, { "PINK", 255, 100, 180 }, { "BROWN", 120, 75, 40 },
}) do
	local color = Color3.fromRGB(info[2], info[3], info[4])
	local item = menuItem(colorMenu, info[1], function() paintSelected(color) end)
	item.BackgroundColor3 = color
	item.TextStrokeTransparency = 0
end
function parseOBJ(content, scale)
	local vertices, objects, used = {}, {}, {}
	local current = { name = "Object_1", faces = {} }
	table.insert(objects, current)
	local lines = content:split("\n")
	for number, raw in ipairs(lines) do
		local line = raw:gsub("\r", ""):gsub("^%s+", "")
		local tokens = line:split(" ")
		if line:find("\t") or line:find("  ") then
			tokens = {}
			for token in line:gmatch("%S+") do table.insert(tokens, token) end
		end
		local kind = tokens[1]
		if kind == "v" then
			local x, y, z = tonumber(tokens[2]), tonumber(tokens[3]), tonumber(tokens[4])
			if not (x and y and z) then error("Bad vertex at line " .. number, 0) end
			table.insert(vertices, Vector3.new(x, y, z) * scale)
		elseif kind == "o" or kind == "g" then
			local name = line:match("^%a%s+(.+)$")
			if name then
				if #current.faces == 0 then
					current.name = name
				else
					current = { name = name, faces = {} }
					table.insert(objects, current)
				end
			end
		elseif kind == "f" then
			local face = {}
			for i = 2, #tokens do
				local index = tonumber(tokens[i]:match("^([^/]+)"))
				if index then
					if index < 0 then index = #vertices + index + 1 end
					if vertices[index] then table.insert(face, index) end
				end
			end
			if #face >= 3 then table.insert(current.faces, face) end
		end
		if number % 100 == 0 then
			progress(number / #lines * 0.15)
			breathe()
		end
	end
	local result = {}
	for _, object in ipairs(objects) do
		if #object.faces > 0 then
			used[object.name] = (used[object.name] or 0) + 1
			if used[object.name] > 1 then object.name = object.name .. " #" .. used[object.name] end
			table.insert(result, object)
		end
	end
	return vertices, result
end
function localMesh(vertices, faces)
	local map, points, newFaces = {}, {}, {}
	for _, face in ipairs(faces) do
		local f = {}
		for _, i in ipairs(face) do
			if not map[i] then
				table.insert(points, vertices[i])
				map[i] = #points
			end
			table.insert(f, map[i])
		end
		table.insert(newFaces, f)
	end
	return points, newFaces
end
function simplify(points, faces, percent)
	local tris = {}
	for _, f in ipairs(faces) do
		for k = 2, #f - 1 do table.insert(tris, { f[1], f[k], f[k + 1] }) end
	end
	if percent >= 100 or #tris <= 4 then return points, faces end
	local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
	for _, p in ipairs(points) do low, high = low:Min(p), high:Max(p) end
	local function cluster(cell)
		local ids, sums, counts, map = {}, {}, {}, {}
		for i, p in ipairs(points) do
			local q = (p - low) / cell
			local key = string.format("%d_%d_%d", math.floor(q.X), math.floor(q.Y), math.floor(q.Z))
			local id = ids[key]
			if not id then
				id = #sums + 1
				ids[key], sums[id], counts[id] = id, Vector3.zero, 0
			end
			sums[id] += p
			counts[id] += 1
			map[i] = id
		end
		local out, seen = {}, {}
		for _, t in ipairs(tris) do
			local a, b, c = map[t[1]], map[t[2]], map[t[3]]
			if a ~= b and b ~= c and a ~= c then
				local order = { a, b, c }
				table.sort(order)
				local key = table.concat(order, "_")
				if not seen[key] then
					seen[key] = true
					table.insert(out, { a, b, c })
				end
			end
		end
		for i, sum in ipairs(sums) do sums[i] = sum / counts[i] end
		return sums, out
	end
	local target = math.max(4, #tris * percent / 100)
	local lo, hi = 0, (high - low).Magnitude
	local bestPoints, bestFaces = points, tris
	for _ = 1, 14 do
		local mid = (lo + hi) / 2
		if mid <= 0 then break end
		local p, f = cluster(mid)
		if #f > target then
			lo = mid
		else
			hi = mid
			if #f >= 4 then bestPoints, bestFaces = p, f end
		end
		breathe()
	end
	return bestPoints, bestFaces
end
function compute(content, key, scale, thick)
	if model and model.key == key and model.content == content then return model end
	local vertices, objects = parseOBJ(content, scale)
	if #objects == 0 then error("No OBJ faces found", 0) end
	local shape = Look.shape
	for i, v in ipairs(vertices) do vertices[i] = v * shape end
	if shape.X * shape.Y * shape.Z < 0 then
		for _, object in ipairs(objects) do
			for _, face in ipairs(object.faces) do
				for i = 1, math.floor(#face / 2) do
					face[i], face[#face - i + 1] = face[#face - i + 1], face[i]
				end
			end
		end
	end
	local result = { key = key, content = content, objects = {}, count = 0, skipped = 0, groupColors = {}, planeColors = {}, polygons = 0, triangles = 0 }
	local function newGroup()
		table.insert(result.groupColors, Color3.fromRGB(math.random(0, 255), math.random(0, 255), math.random(0, 255)))
		return #result.groupColors
	end
	local function newPlane()
		local n = #result.planeColors + 1
		table.insert(result.planeColors, Color3.fromHSV((n * 0.618034) % 1, 0.8, 1))
		return n
	end
	local triCount = 0
	Geo.newTri = function()
		triCount += 1
		return triCount
	end
	local oldMaterials, oldColors, oldAlpha, oldHidden = {}, {}, {}, {}
	if model and model.content == content then
		for _, object in ipairs(model.objects) do
			oldMaterials[object.name] = object.material
			oldColors[object.name] = object.color
			oldAlpha[object.name] = object.transparency
			oldHidden[object.name] = object.hidden
		end
	end
	local seen = {}
	for index, object in ipairs(objects) do
		Status.Text = "Computing: " .. object.name
		Geo.onProgress = function(i, n)
			Status.Text = string.format("%s: triangle %d/%d", object.name, i, n)
		end
		local points, faces = localMesh(vertices, object.faces)
		if Mode ~= "Edges" then points, faces = simplify(points, faces, Look.detail) end
		local records = {}
		for _, face in ipairs(faces) do
			result.polygons += 1
			result.triangles += #face - 2
		end
		Geo.planes = Geo.findPlanes(points, faces, newPlane)
		if Mode == "Solid" then
			result.skipped += Geo.solid(points, faces, thick, Look.budget, records, newGroup)
		elseif Mode == "Edges" then
			result.skipped += Geo.solid(points, faces, thick, Look.budget, records, newGroup, true)
		elseif Mode == "Wire" then
			table.clear(seen)
			Geo.wire(points, faces, thick, records, newGroup, seen)
		else
			Geo.face(points, faces, thick, records, newGroup)
		end
		for i, record in ipairs(records) do record.index = result.count + i end
		result.count += #records
		local entry = {
			name = object.name, records = records, parts = {},
			material = oldMaterials[object.name] or defaultMaterial,
			color = oldColors[object.name],
			transparency = oldAlpha[object.name],
			hidden = oldHidden[object.name],
		}
		for _, record in ipairs(records) do record.owner = entry end
		table.insert(result.objects, entry)
		progress(0.15 + 0.55 * index / #objects)
	end
	local minY, maxY = math.huge, -math.huge
	for _, object in ipairs(result.objects) do
		for _, record in ipairs(object.records) do
			local y = record.cf.Position.Y
			minY, maxY = math.min(minY, y), math.max(maxY, y)
		end
	end
	result.minY, result.maxY = minY, maxY
	local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
	for _, object in ipairs(result.objects) do
		for _, record in ipairs(object.records) do
			low, high = low:Min(record.cf.Position), high:Max(record.cf.Position)
		end
	end
	result.low, result.high = low, high
	result.pivot = result.count > 0 and (low + high) / 2 or Vector3.zero
	return result
end
function makeTemplate()
	local p = Instance.new("Part")
	p.Anchored = true
	p.CastShadow = false
	p.CanCollide = false
	p.CanTouch = false
	p.CanQuery = true
	pcall(function() p.AudioCanCollide = false end)
	p.Material = Enum.Material.SmoothPlastic
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	return p
end
local pendingFolder = nil
local missingBlocks = {}
function gameTemplate(material)
	local folder = game:GetService("ReplicatedStorage"):FindFirstChild("BuildingParts")
	local source = folder and folder:FindFirstChild(material)
	if not source then return nil end
	local part = nil
	if source:IsA("BasePart") then
		part = source
	else
		part = source:IsA("Model") and source.PrimaryPart or nil
		if not part then
			local biggest = 0
			for _, d in ipairs(source:GetDescendants()) do
				if d:IsA("BasePart") then
					local volume = d.Size.X * d.Size.Y * d.Size.Z
					if volume > biggest then part, biggest = d, volume end
				end
			end
		end
	end
	if not part then return nil end
	local archivable = part.Archivable
	part.Archivable = true
	local clone = part:Clone()
	part.Archivable = archivable
	for _, child in ipairs(clone:GetChildren()) do
		if not (child:IsA("Texture") or child:IsA("Decal") or child:IsA("SurfaceAppearance") or child:IsA("DataModelMesh")) then
			child:Destroy()
		elseif child:IsA("SpecialMesh") and child.MeshType == Enum.MeshType.FileMesh then
			child:Destroy()
		end
	end
	clone.Anchored = true
	clone.CanCollide = false
	clone.CanTouch = false
	clone.CanQuery = true
	clone.CastShadow = false
	return clone
end
function spawnPreview()
	local templates = {}
	table.clear(missingBlocks)
	pendingFolder = Instance.new("Model")
	pendingFolder.Name = "OBJ_Preview"
	local done = 0
	for _, object in ipairs(model.objects) do
		object.folder = Instance.new("Model")
		object.folder.Name = object.name
		object.folder.Parent = not object.hidden and pendingFolder or nil
		table.clear(object.parts)
		local template = templates[object.material]
		if not template then
			template = gameTemplate(object.material)
			if not template then
				template = makeTemplate()
				table.insert(missingBlocks, object.material)
			end
			templates[object.material] = template
		end
		for i, record in ipairs(object.records) do
			local p = template:Clone()
			p.Size = record.size
			p.CFrame = worldCF(record)
			p.Color = colorFor(record)
			p.Transparency = alphaFor(record)
			p.Parent = object.folder
			object.parts[i] = p
			done += 1
			if done % 25 == 0 then
				progress(0.7 + 0.3 * done / model.count)
				Status.Text = "Spawning: " .. done .. "/" .. model.count
				breathe()
			end
		end
	end
	for _, template in pairs(templates) do template:Destroy() end
	previewFolder = pendingFolder
	pendingFolder = nil
	previewFolder.Parent = workspace
end
function removePreview()
	if previewFolder then previewFolder:Destroy() previewFolder = nil end
	if pendingFolder then pendingFolder:Destroy() pendingFolder = nil end
end
function missingText()
	if #missingBlocks == 0 then return "" end
	return " | нет модели: " .. table.concat(missingBlocks, ", ")
end
respawn = function()
	if activeJob or not model or not previewFolder then return end
	currentJob += 1
	activeJob = currentJob
	local success, err = pcall(function()
		removePreview()
		spawnPreview()
	end)
	activeJob = nil
	if success then
		progress(1)
		Status.Text = "Preview updated" .. missingText()
	else
		warn("[BALKON] " .. tostring(err))
		Status.Text = "Error: " .. tostring(err)
	end
end
function preview()
	if activeJob then Status.Text = "Already working..." return end
	local character = LocalPlayer.Character
	local root = character and character:FindFirstChild("HumanoidRootPart")
	if not root then Status.Text = "No Character!" return end
	if not isfile or not readfile then Status.Text = "File functions unavailable!" return end
	if not selectedFile or not isfile(selectedFile) then Status.Text = "Select an OBJ file!" return end
	local scale = tonumber(ScaleInput.Text)
	local thick = tonumber(ThickInput.Text)
	if not scale or scale <= 0 or not thick or thick < MIN_BLOCK_SIZE then
		Status.Text = "Scale > 0, Thick >= 0.05"
		return
	end
	local ok, content = pcall(readfile, selectedFile)
	if not ok or type(content) ~= "string" then Status.Text = "Could not read OBJ file!" return end
	currentJob += 1
	activeJob = currentJob
	lastWait = os.clock()
	local started = os.clock()
	local sx, sy, sz = tonumber(Look.sx.Text), tonumber(Look.sy.Text), tonumber(Look.sz.Text)
	local detail, limit = tonumber(Look.detailBox.Text), tonumber(Look.limitBox.Text)
	if not (sx and sy and sz and sx > 0 and sy > 0 and sz > 0) then
		activeJob = nil
		Status.Text = "Stretch X/Y/Z must be > 0"
		return
	end
	detail = math.clamp(detail or 100, 5, 100)
	local shape = Vector3.new(Look.mx and -sx or sx, Look.my and -sy or sy, Look.mz and -sz or sz)
	Geo.split = ColorMode == "Rainbow"
	local tooMany = false
	local success, err = pcall(function()
		local attempts = { { MAX_FILL, 1, 1 } }
		if limit and limit > 0 and Mode ~= "Edges" then
			for _, extra in ipairs({ { 8, 1, 1 }, { 4, 1, 1 }, { 4, 0.7, 1 }, { 4, 0.5, 1 }, { 4, 0.35, 1.5 },
				{ 4, 0.2, 2 }, { 4, 0.1, 2.5 } }) do
				table.insert(attempts, extra)
			end
		end
		local result
		for n, try in ipairs(attempts) do
			Look.shape, Look.budget = shape, try[1]
			Look.detail = math.max(5, detail * try[2])
			local key = table.concat({ selectedFile, scale, thick * try[3], Mode, tostring(Solver.level),
				tostring(Geo.split), tostring(shape), Look.budget, Look.detail }, "|")
			result = compute(content, key, scale, thick * try[3])
			tooMany = limit ~= nil and limit > 0 and result.count > limit
			if not tooMany then break end
			Status.Text = string.format("Limit: %d > %d, try %d", result.count, limit, n + 1)
		end
		table.clear(Look.undo)
		table.clear(Look.redo)
		removePreview()
		model = result
		selected = {}
		previewRotation = CFrame.identity
		previewOrigin = root.Position + Vector3.new(0, 20, 0)
		spawnPreview()
	end)
	activeJob = nil
	if success then
		refreshObjects()
		recolor()
		progress(1)
		Status.Text = string.format("Ready: %d parts, %d skipped, %.1fs", model.count, model.skipped, os.clock() - started) .. missingText()
		if tooMany then Status.Text = string.format("Over limit: %d parts (minimum reached)", model.count) end
	else
		if pendingFolder then pendingFolder:Destroy() pendingFolder = nil end
		progress(0)
		warn("[BALKON] " .. tostring(err))
		Status.Text = err == "cancelled" and "Cancelled" or ("Error: " .. tostring(err))
	end
	updateStats()
end
function findZone()
	local team = LocalPlayer.TeamColor.Name:lower()
	for _, obj in ipairs(workspace:GetChildren()) do
		if obj:IsA("BasePart") and obj.Name:find("Zone") and obj.Name:lower():find(team, 1, true) then
			return obj
		end
	end
	return nil
end
local SaveNameInput = input(Build, UDim2.fromOffset(10, 65), UDim2.new(1, -20, 0, 18), "", "Save name...")
function save()
	if activeJob then Status.Text = "Wait for preview..." return end
	local zone = findZone()
	if not zone then Status.Text = "Zone not found!" return end
	if not model or not previewFolder then Status.Text = "Create preview before saving!" return end
	if not writefile then Status.Text = "File functions unavailable!" return end
	local name = SaveNameInput.Text:gsub("^%s+", ""):gsub("%s+$", "")
	if name == "" then Status.Text = "Enter a model name before saving!" return end
	name = name:gsub('[<>:"/\\|%?%*]', "_")
	currentJob += 1
	activeJob = currentJob
	local success, err = pcall(function()
		local order, groups = {}, {}
		for _, object in ipairs(model.objects) do
			if object.hidden then continue end
			local list = groups[object.material]
			if not list then
				list = {}
				groups[object.material] = list
				table.insert(order, object.material)
			end
			for _, record in ipairs(object.records) do
				local cf = zone.CFrame:ToObjectSpace(worldCF(record))
				local rx, ry, rz = cf:ToEulerAnglesXYZ()
				local color = colorFor(record)
				local p, s = cf.Position, record.size
				table.insert(list, {
					ShowShadow = true,
					CanCollide = true,
					Anchored = true,
					Rotation = string.format("%.3f, %.3f, %.3f", math.deg(rx), math.deg(ry), math.deg(rz)),
					Position = string.format("%.6f, %.6f, %.6f", p.X, p.Y, p.Z),
					Size = string.format("%.6f, %.6f, %.6f", s.X, s.Y, s.Z),
					ID = #list + 1,
					Transparency = alphaFor(record),
					Col = string.format("%.4f,%.4f,%.4f", color.R, color.G, color.B),
				})
				if #list % 100 == 0 then breathe() end
			end
		end
		writefile(name .. ".build", HttpService:JSONEncode({ order, groups }))
	end)
	activeJob = nil
	updateStats()
	Status.Text = success and ("Saved! Parts: " .. StatBlocks.Text) or ("Save failed: " .. tostring(err))
end
local FastBtn
FastBtn = button(Build, "SOLID: PRECISE", UDim2.new(1, -92, 0, 3), UDim2.fromOffset(82, 14), nil, function()
	Solver.level = (Solver.level + 1) % 2
	Solver.fast = Solver.level > 0
	FastBtn.Text = ({ [0] = "SOLID: PRECISE", "SOLID: FAST" })[Solver.level]
end)
button(Build, "PREVIEW", UDim2.fromOffset(10, 42), UDim2.new(0.25, -8, 0, 20), Neon.purple, preview)
button(Build, "BUILD NOW", UDim2.new(0.25, 6, 0, 42), UDim2.new(0.25, -8, 0, 20), Neon.ok, function() Look.buildNow() end)
button(Build, "SAVE .BUILD", UDim2.new(0.5, 2, 0, 42), UDim2.new(0.25, -8, 0, 20), Neon.blue, save)
button(Build, "DELETE", UDim2.new(0.75, -2, 0, 42), UDim2.new(0.25, -8, 0, 20), nil, function()
	currentJob += 1
	removePreview()
	model = nil
	selected = {}
	previewOffset = Vector3.zero
	previewRotation = CFrame.identity
	refreshObjects()
	updateStats()
	progress(0)
	Status.Text = "Cleared"
end)
local Move = frame(Right, UDim2.fromOffset(8, 260), UDim2.new(0.55, -12, 0, 96))
label(Move, "8. MOVE MODEL", UDim2.fromOffset(8, 4), UDim2.fromOffset(100, 14))
local StepInput = input(Move, UDim2.new(1, -48, 0, 2), UDim2.fromOffset(40, 17), "1", "STEP")
function applyTransform()
	for _, object in ipairs(model.objects) do
		for i, part in ipairs(object.parts) do
			part.CFrame = worldCF(object.records[i])
		end
	end
end
function move(direction)
	if activeJob or not model or not previewFolder then Status.Text = "Preview first!" return end
	local step = tonumber(StepInput.Text)
	if not step or step <= 0 then Status.Text = "Invalid STEP!" return end
	Look.push()
	previewOffset += direction * step
	applyTransform()
	Status.Text = "Model moved!"
end
local moves = {
	{ "LEFT", Vector3.new(-1, 0, 0) }, { "UP", Vector3.new(0, 1, 0) }, { "RIGHT", Vector3.new(1, 0, 0) },
	{ "BACK", Vector3.new(0, 0, 1) }, { "DOWN", Vector3.new(0, -1, 0) }, { "FORWARD", Vector3.new(0, 0, -1) },
}
for i, info in ipairs(moves) do
	local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
	button(Move, info[1], UDim2.new(col / 3, 4, 0, 24 + row * 30), UDim2.new(1/3, -8, 0, 24), nil, function()
		move(info[2])
	end)
end
local Rotate = frame(Right, UDim2.new(0.55, 2, 0, 260), UDim2.new(0.45, -10, 0, 96))
label(Rotate, "9. ROTATE", UDim2.fromOffset(8, 4), UDim2.fromOffset(70, 14))
local AngleInput = input(Rotate, UDim2.new(1, -88, 0, 2), UDim2.fromOffset(34, 17), "90", "DEG")
function rotate(rotation)
	if activeJob or not model or not previewFolder then Status.Text = "Preview first!" return end
	Look.push()
	previewRotation = rotation and rotation * previewRotation or CFrame.identity
	applyTransform()
	Status.Text = rotation and "Model rotated!" or "Rotation reset"
end
button(Rotate, "RESET", UDim2.new(1, -50, 0, 2), UDim2.fromOffset(44, 17), nil, function() rotate(nil) end)
for row, axis in ipairs({ "X", "Y", "Z" }) do
	for col, sign in ipairs({ -1, 1 }) do
		button(Rotate, axis .. (sign > 0 and " +" or " −"), UDim2.new((col - 1) * 0.5, 4, 0, 23 + (row - 1) * 24),
			UDim2.new(0.5, -8, 0, 21), nil, function()
				local degrees = tonumber(AngleInput.Text)
				if not degrees then Status.Text = "Invalid angle!" return end
				local a = math.rad(degrees) * sign
				rotate(CFrame.Angles(axis == "X" and a or 0, axis == "Y" and a or 0, axis == "Z" and a or 0))
			end)
	end
end
do
	local function getTool(name)
		local backpack = LocalPlayer:FindFirstChild("Backpack")
		local character = LocalPlayer.Character
		local tool = (backpack and backpack:FindFirstChild(name)) or (character and character:FindFirstChild(name))
		return tool and tool:FindFirstChild("RF")
	end
	local function blocksFolder()
		local owner = LocalPlayer.Name
		pcall(function()
			if LocalPlayer.Settings.ShareBlocks.Value then
				owner = game:GetService("Teams")[LocalPlayer.Team.Name].TeamLeader.Value
			end
		end)
		local blocks = workspace:FindFirstChild("Blocks")
		return blocks and blocks:FindFirstChild(owner)
	end
	local function owned(material)
		local data = LocalPlayer:FindFirstChild("Data")
		local value = data and data:FindFirstChild(material)
		return value and value.Value or 0
	end
	local function needed()
		local need = {}
		for _, object in ipairs(model.objects) do
			if not object.hidden then
				for _, record in ipairs(object.records) do
					local s = record.size
					need[object.material] = (need[object.material] or 0) + math.max(s.X * s.Y * s.Z, 8) / 8
				end
			end
		end
		return need
	end
	local function run(job)
		local zone = findZone()
		if not zone then error("Zone not found!", 0) end
		local build, scaling, painting = getTool("BuildingTool"), getTool("ScalingTool"), getTool("PaintingTool")
		if not (build and scaling and painting) then error("Need Building, Scaling and Painting tools", 0) end
		local folder = blocksFolder()
		if not folder then error("Blocks folder not found", 0) end
		local list, need = {}, needed()
		for _, object in ipairs(model.objects) do
			if not object.hidden then
				for _, record in ipairs(object.records) do
					local cf, s = worldCF(record), record.size
					local offset = zone.CFrame:PointToObjectSpace(cf.Position)
					if math.abs(offset.X) > zone.Size.X / 2 or math.abs(offset.Z) > zone.Size.Z / 2 then
						error("Model is outside your zone: move it", 0)
					end
					table.insert(list, { cf = cf, size = s, material = object.material, color = colorFor(record), alpha = alphaFor(record) })
				end
			end
		end
		local missing = {}
		for material, amount in pairs(need) do
			local lack = math.ceil(amount) - owned(material)
			if lack > 0 then table.insert(missing, material .. " -" .. lack) end
		end
		if #missing > 0 then error("Not enough: " .. table.concat(missing, ", "), 0) end
		local groups = {}
		for index, item in ipairs(list) do
			local group = groups[item.material]
			if not group then group = {} groups[item.material] = group end
			local cf = zone.CFrame:ToObjectSpace(item.cf)
			local rx, ry, rz = cf:ToEulerAnglesXYZ()
			local p, size, color = cf.Position, item.size, item.color
			table.insert(group, {
				ID = index, Anchored = true, CanCollide = true, ShowShadow = true,
				Position = string.format("%.6f, %.6f, %.6f", p.X, p.Y, p.Z),
				Rotation = string.format("%.3f, %.3f, %.3f", math.deg(rx), math.deg(ry), math.deg(rz)),
				Size = string.format("%.6f, %.6f, %.6f", size.X, size.Y, size.Z),
				Col = string.format("%.4f,%.4f,%.4f", color.R, color.G, color.B),
				Transparency = item.alpha,
			})
			if index % 200 == 0 then breathe() end
		end
		local loader = Look.getLoader()
		if currentJob ~= job then return false end
		return loader.build(groups, zone, function(message, percent)
			Status.Text = message
			progress((percent or 0) / 100)
		end)
	end
	Look.buildNow = function()
		if activeJob then Status.Text = "Already working..." return end
		if not model or not previewFolder then Status.Text = "Create preview first" return end
		currentJob += 1
		local job = currentJob
		activeJob = job
		local ok, result = pcall(run, job)
		activeJob = nil
		if not ok then
			warn("[BALKON] " .. tostring(result))
			Status.Text = tostring(result)
		elseif currentJob ~= job then
			Status.Text = "Stopped"
		elseif result then
			Status.Text = "Done!"
		else
			Status.Text = "Nothing built (zone or blocks missing)"
		end
	end
	local row = new("Frame", { Position = UDim2.fromOffset(8, 360), Size = UDim2.new(1, -16, 0, 24), BackgroundTransparency = 1 }, Right)
	button(row, "STOP", UDim2.fromOffset(0, 0), UDim2.new(0.44, -4, 1, 0), Neon.danger, function()
		currentJob += 1
		if Look.loader then Look.loader.stop() end
	end)
	button(row, "CHECK BLOCKS", UDim2.new(0.44, 0, 0, 0), UDim2.new(0.24, -4, 1, 0), Neon.blue, function()
		if not model then Status.Text = "Create preview first" return end
		local parts = {}
		for material, amount in pairs(needed()) do
			local need, have = math.ceil(amount), owned(material)
			table.insert(parts, string.format("%s %d/%d%s", material, have, need,
				have < need and " (-" .. (need - have) .. ")" or " OK"))
		end
		Status.Text = table.concat(parts, ", ")
		print("[BALKON] " .. Status.Text)
	end)
	local function restore(from, to)
		if activeJob or not model or not previewFolder then Status.Text = "Preview first!" return end
		local state = table.remove(from)
		if not state or state.model ~= model then Status.Text = "Nothing to restore" return end
		table.insert(to, Look.snapshot())
		local rebuild = #state.objects ~= #model.objects
		local objects, count = {}, 0
		for i, item in ipairs(state.objects) do
			local object = item.object
			if object.material ~= item.material then rebuild = true end
			object.color, object.transparency = item.color, item.transparency
			object.hidden, object.material = item.hidden, item.material
			objects[i] = object
			count += #object.records
		end
		model.objects, model.count = objects, count
		previewOffset, previewRotation = state.offset, state.rotation
		selected = {}
		if rebuild then
			respawn()
		else
			for _, object in ipairs(model.objects) do
				object.folder.Parent = not object.hidden and previewFolder or nil
			end
			applyTransform()
		end
		refreshObjects()
		recolor()
		updateStats()
		Status.Text = "Restored"
	end
	button(row, "UNDO", UDim2.new(0.68, 0, 0, 0), UDim2.new(0.16, -4, 1, 0), nil, function() restore(Look.undo, Look.redo) end)
	button(row, "REDO", UDim2.new(0.84, 0, 0, 0), UDim2.new(0.16, 0, 1, 0), nil, function() restore(Look.redo, Look.undo) end)
end
do
	local row = new("Frame", { Position = UDim2.fromOffset(8, 388), Size = UDim2.new(1, -144, 0, 24), BackgroundTransparency = 1 }, Right)
	button(row, "TO ZONE", UDim2.fromOffset(0, 0), UDim2.new(0.5, -4, 1, 0), Neon.soft, function()
		if activeJob or not model or not previewFolder then Status.Text = "Create preview first" return end
		local zone = findZone()
		if not zone then Status.Text = "Zone not found!" return end
		local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
		for _, object in ipairs(model.objects) do
			if not object.hidden then
				for _, record in ipairs(object.records) do
					local cf, h = worldCF(record), record.size / 2
					local x, y, z = cf.RightVector * h.X, cf.UpVector * h.Y, cf.LookVector * h.Z
					local reach = Vector3.new(math.abs(x.X) + math.abs(y.X) + math.abs(z.X),
						math.abs(x.Y) + math.abs(y.Y) + math.abs(z.Y), math.abs(x.Z) + math.abs(y.Z) + math.abs(z.Z))
					low, high = low:Min(cf.Position - reach), high:Max(cf.Position + reach)
				end
			end
		end
		if low.X > high.X then return end
		Look.push()
		local middle = (low + high) / 2
		previewOffset += Vector3.new(zone.Position.X - middle.X, zone.Position.Y + zone.Size.Y / 2 - low.Y, zone.Position.Z - middle.Z)
		applyTransform()
		local size = high - low
		Status.Text = string.format("Placed in zone. Size: %.1f x %.1f x %.1f", size.X, size.Y, size.Z)
	end)

	local spinning, start, passed = nil, nil, 0
	local spin
	local function stopSpin()
		if spinning and spinning == model then
			previewRotation = start
			if previewFolder then applyTransform() end
		end
		spinning, spin.Text = nil, "SPIN"
	end
	spin = button(row, "SPIN", UDim2.new(0.5, 0, 0, 0), UDim2.new(0.5, -4, 1, 0), Neon.violet, function()
		if spinning then stopSpin() return end
		if activeJob or not model or not previewFolder then Status.Text = "Create preview first" return end
		if model.count > 3000 then Status.Text = "Too many parts to spin (max 3000)" return end
		spinning, start, spin.Text = model, previewRotation, "STOP SPIN"
	end)
	connect(RunService.Heartbeat, function(dt)
		if not spinning then return end
		if activeJob or spinning ~= model or not previewFolder then stopSpin() return end
		passed += dt
		if passed < 0.05 then return end
		previewRotation = CFrame.Angles(0, passed * 0.8, 0) * previewRotation
		passed = 0
		applyTransform()
	end)
end

do
	local TOOL, ANCHOR = "BALKON TOOL", "BALKON_Anchor"
	for _, place in ipairs({ LocalPlayer:FindFirstChild("Backpack"), LocalPlayer.Character, workspace, CoreGui }) do
		for _, child in ipairs(place:GetChildren()) do
			if child.Name == TOOL or child.Name == ANCHOR then child:Destroy() end
		end
	end
	local anchor = new("Part", {
		Name = ANCHOR, Anchored = true, CanCollide = false, CanTouch = false, CanQuery = false,
		Transparency = 1, Size = Vector3.new(4, 4, 4),
	}, workspace)
	local moveHandles = new("Handles", { Name = TOOL, Style = Enum.HandlesStyle.Movement, Color3 = Neon.green, Visible = false }, CoreGui)
	local rotateHandles = new("ArcHandles", { Name = TOOL, Visible = false }, CoreGui)
	local equipped, mode = false, "MOVE"
	local modeButton
	modeButton = button(ScreenGui, "MODE: MOVE", UDim2.new(0.5, -75, 0, 10), UDim2.fromOffset(150, 34), Neon.purple, function()
		mode = mode == "MOVE" and "ROTATE" or mode == "ROTATE" and "SELECT" or "MOVE"
		modeButton.Text = "MODE: " .. mode
	end)
	modeButton.Visible = false
	local low, lastGesture = nil, 0
	local tool
	local function give()
		if tool then tool:Destroy() end
		tool = new("Tool", { Name = TOOL, RequiresHandle = false, CanBeDropped = false }, LocalPlayer:WaitForChild("Backpack"))
		equipped = false
		tool.Activated:Connect(function()
			if mode ~= "SELECT" or activeJob or not model or low or os.clock() - lastGesture < 0.5 then return end
			local target = LocalPlayer:GetMouse().Target
			if not target then return end
			for _, object in ipairs(model.objects) do
				if object.folder and target.Parent == object.folder then
					selected[object] = not selected[object] or nil
					refreshObjects()
					Status.Text = (selected[object] and "Selected: " or "Unselected: ") .. object.name
					return
				end
			end
		end)
		tool.Equipped:Connect(function() equipped = true end)
		tool.Unequipped:Connect(function() equipped = false end)
	end
	give()
	connect(LocalPlayer.CharacterAdded, function() task.wait(0.5) give() end)
	local savedCamera = nil
	local function lockCamera(on)
		local camera = workspace.CurrentCamera
		if on and not savedCamera then
			savedCamera = camera.CameraType
			camera.CameraType = Enum.CameraType.Scriptable
		elseif not on and savedCamera then
			camera.CameraType = savedCamera
			savedCamera = nil
		end
	end
	moveHandles.MouseButton1Down:Connect(function() lockCamera(true) end)
	rotateHandles.MouseButton1Down:Connect(function() lockCamera(true) end)
	connect(UserInputService.InputEnded, function(i)
		if isPointer(i) then lockCamera(false) end
	end)
	local pad = new("Frame", { Name = "Pad", Position = UDim2.new(1, -176, 0.5, -44), Size = UDim2.fromOffset(168, 76),
		BackgroundTransparency = 1, Visible = false }, ScreenGui)
	local moveNames = { "LEFT", "UP", "FWD", "RIGHT", "DOWN", "BACK" }
	local moveDirs = { Vector3.new(-1, 0, 0), Vector3.new(0, 1, 0), Vector3.new(0, 0, -1),
		Vector3.new(1, 0, 0), Vector3.new(0, -1, 0), Vector3.new(0, 0, 1) }
	local turnNames = { "X −", "Y −", "Z −", "X +", "Y +", "Z +" }
	local padButtons = {}
	for i = 1, 6 do
		local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
		padButtons[i] = button(pad, "", UDim2.fromOffset(col * 57, row * 39), UDim2.fromOffset(53, 36), Neon.panel2, function()
			if mode == "MOVE" then
				move(moveDirs[i])
			elseif mode == "ROTATE" then
				local angle = math.rad(tonumber(AngleInput.Text) or 90) * (row == 0 and -1 or 1)
				rotate(CFrame.fromAxisAngle(Vector3.fromAxis(({ Enum.Axis.X, Enum.Axis.Y, Enum.Axis.Z })[col + 1]), angle))
			end
		end)
	end
	local allButton = button(ScreenGui, "Select all", UDim2.new(0, 12, 0.5, -20), UDim2.fromOffset(130, 36),
		Color3.fromRGB(125, 125, 125), function()
			if activeJob or not model then return end
			local every = true
			for _, object in ipairs(model.objects) do
				if not object.hidden and not selected[object] then every = false end
			end
			selected = {}
			if not every then
				for _, object in ipairs(model.objects) do
					if not object.hidden then selected[object] = true end
				end
			end
			refreshObjects()
		end)
	allButton.TextColor3, allButton.TextSize, allButton.Visible = Color3.fromRGB(160, 255, 70), 14, false
	local box = new("Frame", { BackgroundColor3 = Neon.green, BackgroundTransparency = 0.8, Visible = false }, ScreenGui)
	new("UIStroke", { Color = Neon.green, Thickness = 2 }, box)
	local touches, high = {}, nil
	local function fingers()
		local n = 0
		for _ in pairs(touches) do n += 1 end
		return n
	end
	local function grow()
		for touch in pairs(touches) do
			local p = Vector2.new(touch.Position.X, touch.Position.Y)
			low = low and low:Min(p) or p
			high = high and high:Max(p) or p
		end
		box.Position = UDim2.fromOffset(low.X, low.Y)
		box.Size = UDim2.fromOffset(high.X - low.X, high.Y - low.Y)
		box.Visible = true
	end
	local function pick()
		if activeJob or not model or not previewFolder then return end
		if (high - low).Magnitude < 20 then return end
		local camera = workspace.CurrentCamera
		local found, count = {}, 0
		for _, object in ipairs(model.objects) do
			if not object.hidden then
				for _, part in ipairs(object.parts) do
					local v = camera:WorldToScreenPoint(part.Position)
					if v.Z > 0 and v.X >= low.X and v.X <= high.X and v.Y >= low.Y and v.Y <= high.Y then
						found[object] = true
						count += 1
						break
					end
				end
			end
		end
		selected = found
		refreshObjects()
		Status.Text = "Selected objects: " .. count
	end
	connect(UserInputService.TouchStarted, function(touch, processed)
		if processed or not equipped or mode ~= "SELECT" then return end
		touches[touch] = true
		if fingers() == 2 then
			low, high = nil, nil
			lockCamera(true)
			grow()
		end
	end)
	connect(UserInputService.TouchMoved, function(touch)
		if touches[touch] and low and fingers() >= 2 then grow() end
	end)
	connect(UserInputService.TouchEnded, function(touch)
		if not touches[touch] then return end
		touches[touch] = nil
		if low and box.Visible then
			box.Visible = false
			lastGesture = os.clock()
			pick()
		end
		if fingers() == 0 then
			low, high = nil, nil
			lockCamera(false)
		end
	end)
	local baseOffset, baseRotation = previewOffset, previewRotation
	moveHandles.MouseButton1Down:Connect(function() Look.push() baseOffset = previewOffset end)
	moveHandles.MouseDrag:Connect(function(face, distance)
		if activeJob or not model or not previewFolder then return end
		local step = tonumber(StepInput.Text)
		if step and step > 0 then distance = math.floor(distance / step + 0.5) * step end
		local target = baseOffset + Vector3.fromNormalId(face) * distance
		if target ~= previewOffset then
			previewOffset = target
			applyTransform()
		end
	end)
	local lastAngle = 0
	rotateHandles.MouseButton1Down:Connect(function() Look.push() baseRotation, lastAngle = previewRotation, 0 end)
	rotateHandles.MouseDrag:Connect(function(axis, angle)
		if activeJob or not model or not previewFolder then return end
		angle = math.rad(math.floor(math.deg(angle) / 5 + 0.5) * 5)
		if angle ~= lastAngle then
			lastAngle = angle
			previewRotation = CFrame.fromAxisAngle(Vector3.fromAxis(axis), angle) * baseRotation
			applyTransform()
		end
	end)
	connect(RunService.Heartbeat, function()
		local ready = equipped and model ~= nil and previewFolder ~= nil and not activeJob
		modeButton.Visible = equipped
		pad.Visible = equipped and mode ~= "SELECT"
		allButton.Visible = equipped and mode == "SELECT"
		for i, b in ipairs(padButtons) do
			b.Text = mode == "MOVE" and moveNames[i] or turnNames[i]
		end
		if not equipped then
			table.clear(touches)
			low, high = nil, nil
			box.Visible = false
			lockCamera(false)
		end
		if ready then
			local extent = model.high - model.low
			local side = math.max(4, extent.X, extent.Y, extent.Z)
			anchor.Size = Vector3.new(side, side, side)
			anchor.CFrame = CFrame.new(previewOrigin + previewOffset + model.pivot)
		end
		moveHandles.Adornee = ready and anchor or nil
		rotateHandles.Adornee = ready and anchor or nil
		moveHandles.Visible = ready and mode == "MOVE"
		rotateHandles.Visible = ready and mode == "ROTATE"
	end)
	Look.cleanup = function()
		lockCamera(false)
		tool:Destroy()
		anchor:Destroy()
		moveHandles:Destroy()
		rotateHandles:Destroy()
		for _, h in ipairs(highlights) do h:Destroy() end
	end
end
function tween(object, time, goal, style, direction)
	local t = TweenService:Create(object, TweenInfo.new(time, style or Enum.EasingStyle.Back, direction or Enum.EasingDirection.Out), goal)
	t:Play()
	return t
end
local busy, shownScale = false, 1
local Bubble = new("TextButton", {
	AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 60, 0.5, 0), Size = UDim2.fromOffset(0, 0),
	BackgroundColor3 = Color3.new(1, 1, 1), Text = "♛", TextColor3 = Neon.white, TextSize = 24,
	Font = Enum.Font.GothamBold, BorderSizePixel = 0, Visible = false, Active = true, Draggable = true,
	AutoButtonColor = false,
}, ScreenGui)
new("UICorner", { CornerRadius = UDim.new(1, 0) }, Bubble)
new("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.fromRGB(130, 75, 255), Color3.fromRGB(255, 90, 20)) }, Bubble)
new("UIStroke", { Color = Color3.fromRGB(255, 170, 40), Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, Bubble)
local pressedAt = Vector2.zero
Bubble.MouseButton1Down:Connect(function() pressedAt = Bubble.AbsolutePosition end)
Bubble.MouseButton1Click:Connect(function()
	if busy or (Bubble.AbsolutePosition - pressedAt).Magnitude > 6 then return end
	busy = true
	tween(Bubble, 0.2, { Size = UDim2.fromOffset(0, 0) }, Enum.EasingStyle.Back, Enum.EasingDirection.In).Completed:Wait()
	Bubble.Visible = false
	Main.Visible = true
	tween(uiScale, 0.3, { Scale = shownScale }).Completed:Wait()
	busy = false
end)
button(Header, "—", UDim2.new(1, -54, 0, 9), UDim2.fromOffset(22, 22), nil, function()
	if busy then return end
	busy = true
	shownScale = uiScale.Scale
	tween(uiScale, 0.25, { Scale = 0 }, Enum.EasingStyle.Back, Enum.EasingDirection.In).Completed:Wait()
	Main.Visible = false
	Bubble.Visible = true
	tween(Bubble, 0.3, { Size = UDim2.fromOffset(52, 52) })
	busy = false
end)
button(Header, "X", UDim2.new(1, -28, 0, 9), UDim2.fromOffset(22, 22), Neon.danger, function()
	if busy then return end
	busy = true
	currentJob += 1
	if Look.loader then Look.loader.stop() end
	if pendingFolder then pendingFolder:Destroy() pendingFolder = nil end
	tween(Main, 0.35, { Rotation = 12 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
	tween(uiScale, 0.35, { Scale = 0 }, Enum.EasingStyle.Back, Enum.EasingDirection.In).Completed:Wait()
	for _, c in ipairs(connections) do c:Disconnect() end
	Look.cleanup()
	ScreenGui:Destroy()
end)
local ScalePanel = frame(Main, UDim2.new(1, -128, 1, -34), UDim2.fromOffset(120, 26))
ScalePanel.ZIndex = 500
local autoScale = true
local ScaleLabel = label(ScalePanel, "100%", UDim2.fromOffset(28, 2), UDim2.fromOffset(64, 22))
ScaleLabel.TextXAlignment = Enum.TextXAlignment.Center
function setUIScale(v)
	uiScale.Scale = v
	ScaleLabel.Text = math.floor(v * 100 + 0.5) .. "%"
end
function fitUI()
	local camera = workspace.CurrentCamera
	if not autoScale or not camera then return end
	local size = camera.ViewportSize
	setUIScale(math.clamp(math.min(size.X * 0.94 / 760, size.Y * 0.86 / 520), 0.55, 1))
end
button(ScalePanel, "−", UDim2.fromOffset(2, 2), UDim2.fromOffset(24, 22), nil, function()
	autoScale = false
	setUIScale(math.clamp(uiScale.Scale - 0.05, 0.55, 1.4))
end)
button(ScalePanel, "+", UDim2.fromOffset(94, 2), UDim2.fromOffset(24, 22), nil, function()
	autoScale = false
	setUIScale(math.clamp(uiScale.Scale + 0.05, 0.55, 1.4))
end)
connect(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"), fitUI)
fitUI()
updateStats()
for _, object in ipairs(Main:GetDescendants()) do
	if object:IsA("Frame") or object:IsA("ScrollingFrame") then
		if object.BackgroundColor3 == Neon.panel or object.BackgroundColor3 == Neon.panel2 then
			object.BackgroundTransparency = math.max(object.BackgroundTransparency, 0.35)
		end
	end
end
local FX = { glow = { Color3.fromRGB(110, 50, 180), Color3.fromRGB(130, 75, 255), Color3.fromRGB(200, 120, 255) } }
do
	local FILE = "balkon_backgrounds.json"
	local random, sin, cos, pi, floor, min, max, clamp = math.random, math.sin, math.cos, math.pi, math.floor, math.min, math.max, math.clamp
	local rgb, hsv = Color3.fromRGB, Color3.fromHSV
	local TAU = pi * 2
	local build = {}
	FX.list = {
		{ "galaxy", "Galaxy", "✦" }, { "fire", "Fire", "♨" }, { "water", "Water", "≈" }, { "matrix", "Matrix", "01" },
		{ "neon", "Neon Particles", "•" }, { "aurora", "Aurora", "≋" }, { "lava", "Lava", "▲" }, { "grid", "Cyber Grid", "#" },
		{ "smoke", "Smoke", "☁" }, { "geometry", "Geometry", "△" }, { "snow", "Snowfall", "❄" }, { "petals", "Petals", "✿" },
		{ "lightning", "Lightning", "⚡" }, { "waves", "Waves", "~" }, { "dust", "Golden Dust", "✧" }, { "holo", "Holographic", "◈" },
		{ "bubbles", "Glass Bubbles", "○" }, { "fluid", "Fluid Gradient", "◐" }, { "hexagon", "Hexagon", "⬡" }, { "blackhole", "Black Hole", "◉" },
		{ "magic", "Magic flame", "♦" }, { "blood", "Blood", "▼" }, { "pulsar", "Pulsar", "◎" }, { "fireflies", "Fireflies", "*" }, { "meteors", "Meteors", "☄" },
	}
	local known = {}
	for _, item in ipairs(FX.list) do known[item[1]] = item[2] end
	function FX.title(id) return known[id] or "No effect" end
	FX.limits = {
		speed = { 0, 200, 100 }, amount = { 10, 200, 100 }, size = { 40, 250, 100 }, glow = { 0, 200, 100 },
		opacity = { 0, 100, 90 }, blur = { 0, 100, 30 }, bright = { 30, 170, 100 }, color = { 0, 200, 100 }, smooth = { 0, 100, 50 },
	}
	FX.directions = { "AUTO", "UP", "DOWN", "LEFT", "RIGHT" }
	FX.qualities = { "LOW", "MEDIUM", "HIGH" }
	local QUALITY = { LOW = 0.55, MEDIUM = 1, HIGH = 1.35 }
	local VECTORS = { UP = { 0, -1 }, DOWN = { 0, 1 }, LEFT = { -1, 0 }, RIGHT = { 1, 0 } }

	function FX.defaults(id)
		local t = { direction = "AUTO", quality = "MEDIUM" }
		for k, v in pairs(FX.limits) do t[k] = v[3] end
		return t
	end

	function FX.sanitize(data)
		local s = { enabled = true, anim = true, perf = "AUTO", slots = {}, fx = {}, fav = {}, profiles = {} }
		if type(data) ~= "table" then data = {} end
		if data.enabled == false then s.enabled = false end
		if data.anim == false then s.anim = false end
		if data.perf == "ON" or data.perf == "OFF" then s.perf = data.perf end
		for _, slot in ipairs(type(data.slots) == "table" and data.slots or {}) do
			if #s.slots < 3 and type(slot) == "table" and known[slot.id] then
				table.insert(s.slots, { id = slot.id, power = clamp(tonumber(slot.power) or 100, 0, 100) })
			end
		end
		if #s.slots == 0 then s.slots[1] = { id = "fire", power = 100 } end
		for id, values in pairs(type(data.fx) == "table" and data.fx or {}) do
			if known[id] and type(values) == "table" then
				local t = FX.defaults()
				for k, range in pairs(FX.limits) do t[k] = clamp(tonumber(values[k]) or range[3], range[1], range[2]) end
				if table.find(FX.directions, values.direction) then t.direction = values.direction end
				if QUALITY[values.quality] then t.quality = values.quality end
				s.fx[id] = t
			end
		end
		for id, v in pairs(type(data.fav) == "table" and data.fav or {}) do
			if known[id] and v == true then s.fav[id] = true end
		end
		for name, profile in pairs(type(data.profiles) == "table" and data.profiles or {}) do
			if type(name) == "string" and type(profile) == "table" then s.profiles[name] = profile end
		end
		return s
	end

	local function context(layer, W, H, o, factor, power)
		local c = { W = W, H = H }
		local alpha = o.opacity / 100 * power
		local amount = o.amount / 100 * QUALITY[o.quality] * factor * (0.35 + 0.65 * power)
		local scale = o.size / 100 * clamp(W / 500, 0.45, 1)
		local glow, blur = o.glow / 100, o.blur / 100
		c.direction = VECTORS[o.direction]
		c.sign = (o.direction == "UP" or o.direction == "LEFT") and -1 or 1
		c.scale = scale
		function c.count(n, cap) return clamp(floor(n * amount + 0.5), 1, cap or 160) end
		function c.col(color)
			local h, s, v = color:ToHSV()
			return hsv(h, clamp(s * o.color / 100, 0, 1), clamp(v * o.bright / 100, 0, 1))
		end
		function c.a(t) return clamp(1 - (1 - t) * alpha, 0, 1) end
		function c.box(color, t, w, h, x, y, round, parent)
			local f = new("Frame", {
				AnchorPoint = Vector2.new(0.5, 0.5), BorderSizePixel = 0, ZIndex = layer.ZIndex,
				BackgroundColor3 = c.col(color), BackgroundTransparency = c.a(t),
				Size = UDim2.fromOffset(w, h), Position = UDim2.fromOffset(x or -99, y or -99),
			}, parent or layer)
			if round then new("UICorner", { CornerRadius = UDim.new(1, 0) }, f) end
			return f
		end
		local function halo(f, color, spread, t)
			local h = c.box(color, t, 0, 0, 0, 0, true, f)
			h.Size, h.Position = UDim2.fromScale(spread, spread), UDim2.fromScale(0.5, 0.5)
		end
		function c.dot(color, t, size)
			local f = c.box(color, t, size * scale, size * scale, nil, nil, true)
			if glow > 0 and o.quality ~= "LOW" then halo(f, color, 2 + blur * 2, clamp(1 - 0.18 * glow / (1 + blur), t, 1)) end
			return f
		end
		function c.blob(color, t, size)
			local f = c.box(color, t, size * scale, size * scale, nil, nil, true)
			local edge = clamp(t + (1 - t) * 0.45, 0, 1)
			halo(f, color, 1.25 + blur * 0.6, edge)
			if o.quality ~= "LOW" then halo(f, color, 1.55 + blur, clamp(edge + (1 - edge) * (0.6 - 0.3 * min(glow, 1)), 0, 1)) end
			return f
		end
		function c.line(color, t, thick)
			return c.box(color, t, 1, thick)
		end
		function c.join(f, x1, y1, x2, y2, thick)
			local dx, dy = x2 - x1, y2 - y1
			f.Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2)
			f.Size = UDim2.fromOffset(math.sqrt(dx * dx + dy * dy) + 1, thick)
			f.Rotation = math.deg(math.atan2(dy, dx))
		end
		function c.move(f, x, y) f.Position = UDim2.fromOffset(x, y) end
		return c
	end

	local function field(c, o)
		local items = {}
		local vx, vy = o.vx or 0, o.vy or 0
		if c.direction then
			local m = max(math.sqrt(vx * vx + vy * vy), 18)
			vx, vy = c.direction[1] * m, c.direction[2] * m
		end
		for i = 1, c.count(o.n, o.cap) do
			local size = o.min + random() * (o.max - o.min)
			local f = o.make(size, i)
			items[i] = { f = f, x = random() * c.W, y = random() * c.H, k = 0.5 + random(), p = random() * TAU, base = f.BackgroundTransparency }
		end
		return function(dt, t)
			for _, it in ipairs(items) do
				it.x = (it.x + vx * it.k * dt + 20) % (c.W + 40) - 20
				it.y = (it.y + vy * it.k * dt + 20) % (c.H + 40) - 20
				local sway = o.sway and sin(t * it.k + it.p) * o.sway or 0
				c.move(it.f, it.x + (vy ~= 0 and sway or 0), it.y + (vy == 0 and sway or 0))
				if o.twinkle then it.f.BackgroundTransparency = clamp(it.base + (1 - it.base) * (0.5 + 0.5 * sin(t * 2 * it.k + it.p)) * o.twinkle, 0, 1) end
				if o.spin then it.f.Rotation = (t * 50 * it.k + it.p * 57) % 360 end
			end
		end
	end
	local function both(...)
		local list = { ... }
		return function(dt, t) for _, f in ipairs(list) do f(dt, t) end end
	end
	local function drift(c, colors, n, size, t, speed)
		local items = {}
		for i = 1, c.count(n, 12) do
			items[i] = { f = c.blob(colors[(i - 1) % #colors + 1], t, size * (0.7 + random() * 0.6)), a = 0.3 + random(), b = 0.3 + random(), p = random() * TAU }
		end
		return function(_, time)
			local tm = time * speed * c.sign
			for _, it in ipairs(items) do
				c.move(it.f, c.W * (0.5 + 0.45 * sin(tm * it.a + it.p)), c.H * (0.5 + 0.42 * cos(tm * it.b + it.p * 2)))
			end
		end
	end
	local function columns(c, n, color, t, shape)
		local items, count = {}, c.count(n, 80)
		local w = c.W / count
		for i = 1, count do
			local f = c.box(color, t, w + 1, 10)
			f.AnchorPoint = Vector2.new(0.5, 1)
			items[i] = f
		end
		return function(_, time)
			for i, f in ipairs(items) do
				local h = shape(i / count, time * c.sign, f)
				f.Position = UDim2.fromOffset((i - 0.5) * w, c.H + 1)
				f.Size = UDim2.fromOffset(w + 1, h)
			end
		end
	end
	local function rise(c, n, colors, size, height, speed, spread)
		local items = {}
		local dir = c.direction or { 0, -1 }
		for i = 1, c.count(n) do
			items[i] = { f = c.dot(colors[1], 0.35, size), x = random(), life = random(), k = 0.6 + random() * 0.8, p = random() * TAU }
		end
		return function(dt, t)
			for _, it in ipairs(items) do
				it.life += dt * speed * it.k
				if it.life > 1 then it.life, it.x = it.life % 1, random() end
				local l = it.life
				local x = it.x * c.W + sin(t * 3 + it.p) * spread * l + dir[1] * l * c.W * height
				local y = (dir[2] > 0 and 0 or c.H) + dir[2] * l * c.H * height
				c.move(it.f, x, y)
				it.f.BackgroundColor3 = c.col(colors[min(#colors, floor(l * #colors) + 1)])
				it.f.BackgroundTransparency = c.a(0.3 + l * 0.7)
				local s = size * c.scale * (1 - l * 0.7)
				it.f.Size = UDim2.fromOffset(s, s)
			end
		end
	end

	build.galaxy = function(c)
		local nebula = drift(c, { rgb(110, 50, 200), rgb(40, 90, 220), rgb(200, 60, 150) }, 4, 170, 0.86, 0.07)
		local stars = {}
		for i = 1, c.count(90) do
			local r = math.sqrt(random())
			stars[i] = { f = c.dot(i % 7 == 0 and rgb(150, 190, 255) or rgb(255, 255, 255), random() * 0.4, 1.5 + random() * 2.5),
				r = r, a = r * 7 + (i % 3) * TAU / 3 + random() * 0.7 }
		end
		return both(nebula, function(_, t)
			for _, s in ipairs(stars) do
				local a = s.a + t * c.sign * 0.12 / (s.r + 0.3)
				c.move(s.f, c.W / 2 + cos(a) * s.r * c.W * 0.55, c.H / 2 + sin(a) * s.r * c.H * 0.45)
			end
		end)
	end
	build.fire = function(c)
		if getcustomasset and isfile and isfile("fire.jpg") then
			local ok, asset = pcall(getcustomasset, "fire.jpg")
			if ok then new("ImageLabel", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1), Image = asset, ImageTransparency = c.a(0.6), ScaleType = Enum.ScaleType.Crop, ZIndex = 0 }, c.layer) end
		end
		return both(
			rise(c, 70, { rgb(255, 230, 120), rgb(255, 150, 20), rgb(230, 60, 10), rgb(110, 15, 5) }, 46, 0.55, 0.7, 26),
			rise(c, 30, { rgb(255, 220, 130), rgb(255, 110, 20) }, 5, 0.95, 0.35, 40))
	end
	build.magic = function(c) return rise(c, 80, { FX.glow[3], FX.glow[2], FX.glow[1] }, 40, 0.6, 0.6, 34) end
	build.water = function(c)
		local rays = {}
		for i = 1, c.count(5, 8) do
			local f = c.box(rgb(150, 230, 255), 0.9, 34 * c.scale, c.H * 1.6)
			f.Rotation = 22
			rays[i] = f
		end
		return both(
			columns(c, 45, rgb(20, 110, 200), 0.6, function(x, t) return c.H * (0.24 + 0.04 * sin(x * 11 + t * 1.6) + 0.02 * sin(x * 23 - t * 2.3)) end),
			field(c, { n = 28, min = 4, max = 13, vy = -30, sway = 7, make = function(s) return c.dot(rgb(170, 235, 255), 0.55, s) end }),
			function(_, t)
				for i, f in ipairs(rays) do c.move(f, (i / #rays * c.W + t * 14 * c.sign + sin(t + i) * 30) % (c.W + 80) - 40, c.H / 2) end
			end)
	end
	build.matrix = function(c)
		local drops = {}
		local glyphs = { "0", "1", "Z", "7", "X", "+", "=", "4", "9", "Ξ" }
		local size = max(8, floor(14 * c.scale))
		local down = not (c.direction and c.direction[2] < 0)
		for i = 1, c.count(26, 50) do
			local x = random() * c.W
			local cells = {}
			for k = 1, 7 do
				cells[k] = new("TextLabel", { BackgroundTransparency = 1, Size = UDim2.fromOffset(size, size), Font = Enum.Font.Code, TextSize = size,
					Text = glyphs[random(#glyphs)], ZIndex = 0, TextColor3 = c.col(k == 1 and rgb(210, 255, 210) or rgb(30, 230, 90)),
					TextTransparency = c.a((k - 1) / 7) }, c.layer)
			end
			drops[i] = { cells = cells, x = x, y = random() * c.H, v = 50 + random() * 110 }
		end
		return function(dt)
			for _, d in ipairs(drops) do
				d.y = (d.y + d.v * dt) % (c.H + size * 7)
				for k, cell in ipairs(d.cells) do
					local y = d.y - (k - 1) * size
					cell.Position = UDim2.fromOffset(d.x, down and y or c.H - y)
				end
				if random() < 0.12 then d.cells[random(7)].Text = glyphs[random(#glyphs)] end
			end
		end
	end
	build.neon = function(c)
		local hues = { rgb(0, 220, 255), rgb(255, 50, 200), rgb(140, 80, 255), rgb(60, 255, 170) }
		return field(c, { n = 55, min = 3, max = 9, vx = 16, vy = -20, sway = 24, twinkle = 0.5, make = function(s, i) return c.dot(hues[i % 4 + 1], 0.1, s) end })
	end
	build.aurora = function(c)
		return columns(c, 42, rgb(80, 255, 180), 0.55, function(x, t, f)
			if not f:FindFirstChildOfClass("UIGradient") then
				new("UIGradient", { Rotation = 90, Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1),
					NumberSequenceKeypoint.new(0.45, 0.1), NumberSequenceKeypoint.new(1, 1) }) }, f)
			end
			f.BackgroundColor3 = c.col(hsv((0.42 + 0.3 * sin(x * 3 + t * 0.25)) % 1, 0.75, 1))
			return c.H * (0.65 + 0.2 * sin(x * 7 + t * 0.6) + 0.12 * sin(x * 17 - t * 0.9))
		end)
	end
	build.lava = function(c)
		local cracks = {}
		for i = 1, c.count(9, 16) do
			local x, y = random() * c.W, random() * c.H
			for _ = 1, 7 do
				local nx, ny = x + (random() - 0.5) * 90, y + random() * 50 - 15
				local f = c.line(rgb(255, 90, 10), 0.3, 1)
				c.join(f, x, y, nx, ny, 3 * c.scale)
				table.insert(cracks, { f = f, p = i + y * 0.02 })
				x, y = nx, ny
			end
		end
		local flow = drift(c, { rgb(255, 60, 0), rgb(255, 130, 0), rgb(170, 20, 0) }, 6, 100, 0.82, 0.12)
		return both(flow, function(_, t)
			for _, k in ipairs(cracks) do
				local heat = 0.5 + 0.5 * sin(t * 2 * c.sign - k.p * 2)
				k.f.BackgroundColor3 = c.col(rgb(150, 20, 0):Lerp(rgb(255, 200, 40), heat))
				k.f.BackgroundTransparency = c.a(0.55 - heat * 0.45)
			end
		end)
	end
	build.grid = function(c)
		local horizon = c.H * 0.45
		for i = -c.count(9, 14), c.count(9, 14) do
			local f = c.line(rgb(80, 120, 255), 0.55, 1)
			c.join(f, c.W / 2 + i * 14, horizon, c.W / 2 + i * c.W * 0.14, c.H, 1.5)
		end
		local rows = {}
		for i = 1, c.count(12, 20) do rows[i] = c.box(rgb(190, 80, 255), 0.35, c.W, 2) end
		local sun = c.blob(rgb(255, 60, 170), 0.6, 90)
		c.move(sun, c.W / 2, horizon - 40 * c.scale)
		return function(_, t)
			for i, f in ipairs(rows) do
				local d = ((i / #rows) + t * 0.22 * c.sign) % 1
				c.move(f, c.W / 2, horizon + d * d * (c.H - horizon))
				f.BackgroundTransparency = c.a(0.9 - d * 0.7)
			end
		end
	end
	build.smoke = function(c)
		local hues = { rgb(130, 90, 200), rgb(80, 130, 210), rgb(190, 100, 160) }
		return field(c, { n = 18, cap = 36, min = 50, max = 130, vx = 8, vy = -12, sway = 30, make = function(s, i) return c.blob(hues[i % 3 + 1], 0.92, s) end })
	end
	build.geometry = function(c)
		local shapes = {}
		for i = 1, c.count(10, 20) do
			local sides, lines = 3 + i % 4, {}
			for k = 1, sides do lines[k] = c.line(hsv(0.6 + random() * 0.2, 0.7, 1), 0.35, 1) end
			shapes[i] = { lines = lines, x = random() * c.W, y = random() * c.H, r = (20 + random() * 45) * c.scale,
				s = (random() - 0.5) * 1.2, v = 6 + random() * 14 }
		end
		return function(dt, t)
			local d = c.direction or { 0, -1 }
			for _, s in ipairs(shapes) do
				s.x = (s.x + d[1] * s.v * dt + 60) % (c.W + 120) - 60
				s.y = (s.y + d[2] * s.v * dt + 60) % (c.H + 120) - 60
				local n = #s.lines
				for k, f in ipairs(s.lines) do
					local a, b = t * s.s + k / n * TAU, t * s.s + (k + 1) / n * TAU
					c.join(f, s.x + cos(a) * s.r, s.y + sin(a) * s.r, s.x + cos(b) * s.r, s.y + sin(b) * s.r, 1.5)
				end
			end
		end
	end
	build.snow = function(c)
		return field(c, { n = 80, min = 2, max = 8, vy = 34, sway = 18, make = function(s) return c.dot(rgb(235, 245, 255), 0.1 + random() * 0.3, s) end })
	end
	build.petals = function(c)
		return field(c, { n = 35, min = 8, max = 16, vx = 14, vy = 30, sway = 30, spin = true, make = function(s, i)
			local f = c.box(i % 3 == 0 and rgb(255, 225, 235) or rgb(255, 140, 185), 0.15, s * c.scale, s * 0.6 * c.scale)
			new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, f)
			return f
		end })
	end
	build.lightning = function(c)
		local flash = c.box(rgb(150, 170, 255), 1, c.W, c.H, c.W / 2, c.H / 2)
		local bolts = {}
		for i = 1, c.count(2, 4) do
			local lines = {}
			for k = 1, 11 do lines[k] = c.line(rgb(190, 210, 255), 1, 2) end
			bolts[i] = { lines = lines, wait = random() * 2, life = 0 }
		end
		return function(dt)
			local light = 0
			for _, b in ipairs(bolts) do
				b.wait -= dt
				if b.wait <= 0 then
					b.wait, b.life = 0.8 + random() * 2.5, 1
					local x, y = random() * c.W, 0
					local side = c.direction and c.direction[1] ~= 0
					if side then x, y = 0, random() * c.H end
					for _, f in ipairs(b.lines) do
						local nx = x + (side and c.W / 11 * c.direction[1] or (random() - 0.5) * 60)
						local ny = y + (side and (random() - 0.5) * 60 or c.H / 11)
						if side and c.direction[1] < 0 and x == 0 then x, nx = c.W, c.W - c.W / 11 end
						c.join(f, x, y, nx, ny, 2.5 * c.scale)
						x, y = nx, ny
					end
				end
				b.life = max(0, b.life - dt * 3)
				light = max(light, b.life)
				for _, f in ipairs(b.lines) do f.BackgroundTransparency = c.a(1 - b.life) end
			end
			flash.BackgroundTransparency = c.a(1 - light * light * 0.18)
		end
	end
	build.waves = function(c)
		local parts = {}
		for i, color in ipairs({ rgb(90, 50, 200), rgb(60, 110, 255), rgb(120, 220, 255) }) do
			parts[i] = columns(c, 34, color, 0.6, function(x, t)
				return c.H * (0.55 - i * 0.11 + 0.08 * sin(x * (5 + i * 2) + t * (0.7 + i * 0.3)) )
			end)
		end
		return both(parts[1], parts[2], parts[3])
	end
	build.dust = function(c)
		return field(c, { n = 90, min = 1.5, max = 5, vx = 7, vy = -9, sway = 14, twinkle = 0.9, make = function(s) return c.dot(rgb(255, 200 + random(45), 80), 0.05, s) end })
	end
	build.holo = function(c)
		local bands = {}
		for i = 1, c.count(7, 12) do
			local f = c.box(rgb(255, 255, 255), 0.75, 100 * c.scale, c.H * 1.8)
			f.Rotation = 28
			local g = new("UIGradient", { Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0), NumberSequenceKeypoint.new(1, 1) }) }, f)
			bands[i] = { f = f, g = g }
		end
		return function(_, t)
			for i, b in ipairs(bands) do
				local h = (i / #bands + t * 0.08) % 1
				b.g.Color = ColorSequence.new(c.col(hsv(h, 0.7, 1)), c.col(hsv((h + 0.3) % 1, 0.7, 1)))
				c.move(b.f, (i / #bands * (c.W + 160) + t * 26 * c.sign) % (c.W + 160) - 80, c.H / 2)
			end
		end
	end
	build.bubbles = function(c)
		return field(c, { n = 16, cap = 32, min = 24, max = 70, vx = 5, vy = -16, sway = 20, make = function(s)
			local f = c.box(rgb(150, 200, 255), 0.9, s * c.scale, s * c.scale, nil, nil, true)
			new("UIStroke", { Color = c.col(rgb(200, 230, 255)), Transparency = c.a(0.45), Thickness = 1.5 }, f)
			local shine = c.box(rgb(255, 255, 255), 0.35, s * 0.18 * c.scale, s * 0.18 * c.scale, nil, nil, true, f)
			shine.Position = UDim2.fromScale(0.3, 0.28)
			return f
		end })
	end
	build.fluid = function(c)
		return drift(c, { rgb(120, 40, 230), rgb(30, 120, 255), rgb(240, 50, 160), rgb(20, 200, 190) }, 7, 210, 0.76, 0.18)
	end
	build.hexagon = function(c)
		local cells = {}
		local r = max(30 * c.scale * math.sqrt(100 / c.count(100, 200)), math.sqrt(c.W * c.H / 170), 12)
		local w, h = r * 1.732, r * 1.5
		for row = 0, floor(c.H / h) do
			for col = 0, floor(c.W / w) do
				if #cells >= 90 then break end
				local x, y = col * w + (row % 2) * w / 2, row * h
				local lines = {}
				for k = 1, 3 do
					local a, b = (k - 0.5) * TAU / 6, (k + 0.5) * TAU / 6
					lines[k] = c.line(rgb(90, 100, 230), 0.75, 1)
					c.join(lines[k], x + cos(a) * r, y + sin(a) * r, x + cos(b) * r, y + sin(b) * r, 1.2)
				end
				table.insert(cells, { lines = lines, fill = c.dot(rgb(130, 90, 255), 1, r * 0.9 / c.scale), x = x, y = y, p = random() * TAU })
				c.move(cells[#cells].fill, x, y)
			end
		end
		return function(_, t)
			for _, cell in ipairs(cells) do
				local v = max(0, sin(t * 1.5 * c.sign + cell.p)) ^ 8
				cell.fill.BackgroundTransparency = c.a(1 - v * 0.65)
				for _, f in ipairs(cell.lines) do f.BackgroundTransparency = c.a(0.75 - v * 0.6) end
			end
		end
	end
	build.blackhole = function(c)
		local cx, cy, R = c.W / 2, c.H / 2, min(c.W, c.H) * 0.5
		local rings = {}
		for i = 1, c.count(5, 8) do
			local s = R * (0.45 + i * 0.22) * (c.scale + 0.3)
			local f = c.box(rgb(0, 0, 0), 1, s, s, cx, cy, true)
			local stroke = new("UIStroke", { Color = c.col(hsv(0.05 + i * 0.03, 0.85, 1)), Transparency = c.a(0.1 * i), Thickness = 3 }, f)
			local g = new("UIGradient", { Transparency = NumberSequence.new(0, 1) }, stroke)
			rings[i] = { g = g, v = 140 / i }
		end
		local dust = {}
		for i = 1, c.count(70) do dust[i] = { f = c.dot(rgb(255, 180 + random(70), 120), 0.2, 2 + random() * 3), r = random(), a = random() * TAU } end
		c.box(rgb(0, 0, 0), 0, R * 0.42, R * 0.42, cx, cy, true)
		return function(dt, t)
			for i, r in ipairs(rings) do r.g.Rotation = (t * r.v * c.sign + i * 50) % 360 end
			for _, d in ipairs(dust) do
				d.r -= dt * 0.12
				if d.r < 0.12 then d.r = 1 end
				d.a += dt * c.sign * 0.5 / d.r
				c.move(d.f, cx + cos(d.a) * d.r * c.W * 0.5, cy + sin(d.a) * d.r * c.H * 0.4)
			end
		end
	end
	build.blood = function(c)
		return field(c, { n = 35, min = 3, max = 9, vy = 70, make = function(s)
			local f = c.box(rgb(170, 5, 15), 0.15, s * c.scale, s * 2.2 * c.scale)
			new("UICorner", { CornerRadius = UDim.new(0.5, 0) }, f)
			return f
		end })
	end
	build.pulsar = function(c)
		local rings = {}
		for i = 1, c.count(6, 10) do
			local f = c.box(rgb(0, 0, 0), 1, 1, 1, c.W / 2, c.H / 2, true)
			rings[i] = { f = f, s = new("UIStroke", { Color = c.col(rgb(120, 190, 255)), Thickness = 2 * c.scale }, f) }
		end
		local core = c.blob(rgb(200, 230, 255), 0.3, 34)
		c.move(core, c.W / 2, c.H / 2)
		return function(_, t)
			for i, r in ipairs(rings) do
				local d = (i / #rings + t * 0.25 * c.sign) % 1
				r.f.Size = UDim2.fromOffset(d * c.W, d * c.W)
				r.s.Transparency = c.a(d)
			end
		end
	end
	build.fireflies = function(c)
		return field(c, { n = 35, min = 3, max = 7, vx = 9, vy = -5, sway = 40, twinkle = 1, make = function(s) return c.dot(rgb(200, 255, 90), 0.05, s) end })
	end
	build.meteors = function(c)
		return field(c, { n = 14, cap = 28, min = 30, max = 90, vx = -190, vy = 120, make = function(s)
			local f = c.box(rgb(255, 210, 150), 0.1, s * c.scale, 2 * c.scale)
			new("UIGradient", { Transparency = NumberSequence.new(0, 1) }, f)
			f.Rotation = -32
			return f
		end })
	end

	local slow, fast, factor, average = 0, 0, 1, 1 / 60
	local version = 0
	function FX.changed()
		version += 1
		FX.dirtySave = os.clock()
	end
	function FX.monitor(dt)
		average += (dt - average) * 0.05
		if FX.dirtySave and os.clock() - FX.dirtySave > 1 then FX.save() end
		local mode = FX.state.perf
		local wanted = factor
		if mode == "ON" then wanted = 0.5
		elseif mode == "OFF" then wanted = 1
		else
			slow = average > 1 / 35 and slow + dt or 0
			fast = average < 1 / 50 and fast + dt or 0
			if slow > 3 then wanted = 0.5 elseif fast > 10 then wanted = 1 end
		end
		if wanted ~= factor then factor, slow, fast = wanted, 0, 0 version += 1 end
	end

	function FX.new(parent, name, W, H, zindex, preview)
		local layer = new("Frame", { Name = name, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1,
			ClipsDescendants = true, ZIndex = zindex }, parent)
		local self = { layer = layer }
		local parts, seen, waited, passed = {}, nil, 1, 0
		function self.clear()
			for _, part in ipairs(parts) do part.folder:Destroy() end
			parts, seen = {}, nil
		end
		local function rebuild()
			self.clear()
			seen = version
			local state = FX.state
			local slots = preview and { { id = preview, power = 100 } } or state.slots
			if not preview and not state.enabled then return end
			for _, slot in ipairs(slots) do
				local o = state.fx[slot.id] or FX.defaults()
				if preview then o = table.clone(o) o.amount, o.quality = 35, "LOW" end
				local folder = new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = zindex }, layer)
				local c = context(folder, W, H, o, preview and 1 or factor, slot.power / 100)
				c.layer = folder
				local ok, update = pcall(build[slot.id], c)
				if ok then
					local part = { folder = folder, update = update, options = o, time = random() * 10 }
					table.insert(parts, part)
					pcall(update, 0.05, part.time)
				else
					folder:Destroy()
					warn("[BALKON] background " .. slot.id .. ": " .. tostring(update))
				end
			end
		end
		function self.set()
			if seen ~= version then rebuild() end
		end
		function self.step(dt)
			waited += dt
			if seen ~= version and waited > 0.15 then waited = 0 rebuild() end
			if not FX.state.anim or #parts == 0 then return end
			passed += dt
			local o = parts[1].options
			local rate = preview and 12 or (factor < 1 and 20 or 20 + o.smooth * 0.4)
			if passed < 1 / rate - 0.002 then return end
			local elapsed = min(passed, 0.1)
			passed = 0
			for _, part in ipairs(parts) do
				local step = elapsed * part.options.speed / 100
				part.time += step
				if step > 0 then part.update(step, part.time) end
			end
		end
		return self
	end
	function FX.tint() end

	function FX.save()
		FX.dirtySave = nil
		if writefile then pcall(writefile, FILE, HttpService:JSONEncode(FX.state)) end
	end
	function FX.load(oldEffect)
		local data
		pcall(function()
			if isfile and isfile(FILE) then data = HttpService:JSONDecode(readfile(FILE)) end
		end)
		if not data then
			local id = oldEffect == "sakura" and "petals" or oldEffect
			data = { enabled = oldEffect ~= "none", slots = { { id = id, power = 100 } } }
		end
		FX.state = FX.sanitize(data)
		version += 1
	end
	FX.state = FX.sanitize()
end
do
	local FILE = "balkon_settings.json"
	local rgb = Color3.fromRGB
	local defaults = { theme = "Neon", alpha = 0, text = 1, round = 6, effect = "fire", speed = 1, density = 1, bright = 1, anim = true,
		lock = false, toast = true, pad = 1, scale = 0, lang = "en" }
	local cfg = table.clone(defaults)
	pcall(function()
		if isfile and isfile(FILE) then
			local data = HttpService:JSONDecode(readfile(FILE))
			for k, v in pairs(data) do
				if type(v) == type(defaults[k]) then cfg[k] = v end
			end
			if data.fire == false and not data.effect then cfg.effect = "none" end
		end
	end)
	local baseText, baseAlpha = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
	local function style(o)
		if o:FindFirstAncestor("FX") or o:FindFirstAncestor("FXPreview") then return end
		if o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox") then
			baseText[o] = baseText[o] or o.TextSize
			o.TextSize = math.floor(baseText[o] * cfg.text + 0.5)
		end
		if o:IsA("UICorner") and o.CornerRadius.Scale == 0 then
			o.CornerRadius = UDim.new(0, cfg.round)
		end
		if (o:IsA("Frame") or o:IsA("ScrollingFrame")) and (o == Main or o.Parent == Main or o.Parent == Right) then
			baseAlpha[o] = baseAlpha[o] or o.BackgroundTransparency
			if baseAlpha[o] < 1 then
				o.BackgroundTransparency = baseAlpha[o] + (1 - baseAlpha[o]) * cfg.alpha / 100
			end
		end
	end
	local FILE_THEMES = "balkon_themes.json"
	local ROLES = { "bg", "panel", "panel2", "dark", "input", "stroke", "track", "purple", "blue", "soft", "deep",
		"violet", "ok", "danger", "white", "muted", "green", "glow1", "glow2", "glow3" }
	local TITLES = { bg = "Background", panel = "Panels", panel2 = "Buttons", dark = "Dark panels", input = "Input fields",
		stroke = "Borders", track = "Slider tracks", purple = "Accent", blue = "Second accent", soft = "Soft buttons",
		deep = "Deep buttons", violet = "Paint button", ok = "Build button", danger = "Danger buttons", white = "Text",
		muted = "Muted text", green = "Status", glow1 = "Glow back", glow2 = "Glow middle", glow3 = "Glow front" }
	local presets = {
		{ "Crimson", rgb(120,10,45), rgb(205,30,75), rgb(160,40,110), rgb(255,90,120) },
		{ "Mints", rgb(20,110,100), rgb(20,160,130), rgb(30,140,170), rgb(140,255,210) },
		{ "Galaxy", rgb(50,30,120), rgb(110,70,220), rgb(50,80,200), rgb(170,150,255) },
		{ "Fire", rgb(130,45,0), rgb(225,90,10), rgb(200,40,20), rgb(255,180,40) },
		{ "Water", rgb(0,50,120), rgb(20,110,220), rgb(20,160,210), rgb(120,210,255) },
		{ "Blood", rgb(70,0,5), rgb(150,0,15), rgb(100,10,30), rgb(230,30,30) },
		{ "Ocean", rgb(0,70,95), rgb(0,140,165), rgb(20,95,180), rgb(70,230,220) },
		{ "Neon", rgb(65,60,120), rgb(130,75,255), rgb(45,130,255), rgb(200,120,255) },
		{ "Cyberpunk", rgb(90,20,120), rgb(230,30,160), rgb(120,50,230), rgb(0,240,255) },
		{ "Aurora", rgb(10,80,90), rgb(30,160,130), rgb(110,80,200), rgb(120,255,170) },
		{ "Sunset", rgb(120,50,70), rgb(230,100,60), rgb(210,60,130), rgb(255,180,110) },
		{ "Midnight", rgb(20,25,60), rgb(55,70,150), rgb(40,55,110), rgb(100,130,220) },
		{ "Emerald", rgb(0,85,50), rgb(0,160,90), rgb(20,120,100), rgb(90,255,160) },
		{ "Amethyst", rgb(80,30,110), rgb(150,70,200), rgb(110,60,170), rgb(220,150,255) },
		{ "Toxic", rgb(50,90,0), rgb(80,160,0), rgb(120,140,0), rgb(170,255,0) },
		{ "Arctic", rgb(90,140,175), rgb(60,145,200), rgb(100,160,190), rgb(225,250,255) },
		{ "Solar", rgb(125,95,0), rgb(190,145,0), rgb(200,110,0), rgb(255,225,70) },
		{ "Shadow", rgb(14,14,16), rgb(55,55,62), rgb(42,42,50), rgb(90,90,105) },
		{ "Rose", rgb(130,55,85), rgb(210,90,140), rgb(180,100,170), rgb(255,180,205) },
		{ "Plasma", rgb(70,10,150), rgb(160,40,255), rgb(20,90,255), rgb(0,200,255) },
		{ "Lava", rgb(105,15,0), rgb(215,50,0), rgb(230,110,0), rgb(255,80,0) },
		{ "Diamond", rgb(75,100,130), rgb(100,140,180), rgb(120,130,170), rgb(200,235,255) },
		{ "Forest", rgb(40,80,35), rgb(70,130,55), rgb(120,100,50), rgb(160,210,90) },
		{ "Holographic", rgb(80,70,130), rgb(150,90,220), rgb(0,150,190), rgb(255,140,210) },
	}
	local animated = { Aurora = 0.35, Holographic = 1 }
	local black, white = Color3.new(0, 0, 0), Color3.new(1, 1, 1)

	local function build(p)
		local base, accent, second, glow = p[2], p[3], p[4], p[5]
		local function shade(t) return black:Lerp(base, t) end
		return {
			bg = shade(0.09), panel = shade(0.17), panel2 = shade(0.27), dark = shade(0.13), input = shade(0.31),
			stroke = shade(0.75), track = shade(0.4), purple = accent, blue = second,
			soft = second:Lerp(black, 0.3), deep = second:Lerp(black, 0.55), violet = accent:Lerp(black, 0.35),
			ok = rgb(30, 115, 80):Lerp(accent, 0.2), danger = rgb(130, 35, 60):Lerp(accent, 0.15),
			white = white:Lerp(accent, 0.08), muted = rgb(145, 145, 160):Lerp(glow, 0.2),
			green = glow:Lerp(white, 0.25), glow1 = accent:Lerp(black, 0.3), glow2 = accent, glow3 = glow,
		}
	end

	local store = { custom = {}, fav = {} }
	pcall(function()
		if isfile and isfile(FILE_THEMES) then
			local data = HttpService:JSONDecode(readfile(FILE_THEMES))
			if type(data.custom) == "table" then store.custom = data.custom end
			if type(data.fav) == "table" then store.fav = data.fav end
		end
	end)
	local function saveThemes()
		if writefile then pcall(writefile, FILE_THEMES, HttpService:JSONEncode(store)) end
	end

	local function paletteOf(name)
		local own = store.custom[name]
		if own then
			local palette = build(presets[8])
			for _, role in ipairs(ROLES) do
				pcall(function() palette[role] = Color3.fromHex(own[role]) end)
			end
			return palette
		end
		for _, p in ipairs(presets) do
			if p[1] == name then return build(p) end
		end
		return nil
	end

	local function names()
		local list, own = {}, {}
		for _, p in ipairs(presets) do table.insert(list, p[1]) end
		for name in pairs(store.custom) do table.insert(own, name) end
		table.sort(own)
		for _, name in ipairs(own) do table.insert(list, name) end
		local order = {}
		for i, name in ipairs(list) do order[name] = i end
		table.sort(list, function(a, b)
			local fa, fb = store.fav[a] == true, store.fav[b] == true
			if fa ~= fb then return fa end
			return order[a] < order[b]
		end)
		return list
	end

	local function unique(palette)
		local used, out = {}, {}
		for _, role in ipairs(ROLES) do
			local c = palette[role]
			while used[c:ToHex()] do
				local r, g, b = math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5)
				c = rgb(r, g, b < 255 and b + 1 or b - 7)
			end
			used[c:ToHex()] = true
			out[role] = c
		end
		return out
	end

	local current = {}
	for _, role in ipairs(ROLES) do current[role] = Neon[role] or Neon.purple end
	current = unique(current)
	local running = {}

	local glowStroke = new("UIStroke", { Thickness = 2, Color = white, Transparency = 0.2 }, Main)
	local glowGradient = new("UIGradient", {}, glowStroke)
	local line = new("Frame", { Position = UDim2.new(0, 8, 1, -3), Size = UDim2.new(1, -16, 0, 2),
		BorderSizePixel = 0, BackgroundColor3 = white }, Header)
	local lineGradient = new("UIGradient", {}, line)
	local headerGradient = new("UIGradient", { Rotation = 15 }, Header)

	local function fixed(o)
		return o:FindFirstAncestor("Cards") ~= nil or o:FindFirstAncestor("FX") ~= nil or o:FindFirstAncestor("FXPreview") ~= nil or o == line or o == glowStroke
	end

	local function shadeButton(o)
		if not o:IsA("TextButton") or fixed(o) then return end
		local shade = o:FindFirstChild("Shade")
		if not shade then
			if o:FindFirstChildOfClass("UIGradient") then return end
			shade = new("UIGradient", { Name = "Shade", Rotation = 90 }, o)
		end
		shade.Color = ColorSequence.new(white, white:Lerp(current.purple, 0.3))
	end

	local mainFX = FX.new(Main, "FX", 760, 520, 0)
	local previewFX

	local function decorate(shift)
		local function turn(c)
			local h, sat, v = c:ToHSV()
			return Color3.fromHSV((h + shift) % 1, sat, v)
		end
		local flow = ColorSequence.new({
			ColorSequenceKeypoint.new(0, turn(current.glow2)),
			ColorSequenceKeypoint.new(0.5, turn(current.glow3)),
			ColorSequenceKeypoint.new(1, turn(current.blue)),
		})
		glowGradient.Color, lineGradient.Color = flow, flow
		headerGradient.Color = ColorSequence.new(white, white:Lerp(turn(current.glow3), 0.45))
		FX.glow = { current.glow1, current.glow2, current.glow3 }
		FX.tint(mainFX.layer, turn)
		if previewFX then FX.tint(previewFX.layer, turn) end
	end

	local function setPalette(palette, smooth)
		for _, item in ipairs(running) do
			item[4]:Cancel()
			pcall(function() item[1][item[2]] = item[3] end)
		end
		table.clear(running)
		local target, map = unique(palette), {}
		for _, role in ipairs(ROLES) do
			map[current[role]:ToHex()] = target[role]
			if Neon[role] then Neon[role] = target[role] end
		end
		current = target
		for _, o in ipairs(ScreenGui:GetDescendants()) do
			if not fixed(o) and not o:GetAttribute("Glow") then
				local props = {}
				if o:IsA("UIStroke") then
					props = { "Color" }
				elseif o:IsA("GuiObject") then
					props = { "BackgroundColor3" }
					if o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox") then table.insert(props, "TextColor3") end
					if o:IsA("TextBox") then table.insert(props, "PlaceholderColor3") end
				end
				for _, prop in ipairs(props) do
					local value = map[o[prop]:ToHex()]
					if value and value ~= o[prop] then
						if smooth and cfg.anim then
							local tween = TweenService:Create(o, TweenInfo.new(0.4), { [prop] = value })
							table.insert(running, { o, prop, value, tween })
							tween:Play()
						else
							o[prop] = value
						end
					end
				end
				shadeButton(o)
			end
		end
		decorate(0)
	end

	local passed, phase = 0, 0
	connect(RunService.Heartbeat, function(dt)
		passed += dt
		local speed = animated[cfg.theme]
		if passed < 0.1 or not speed or not cfg.anim or not Main.Visible then return end
		phase += passed * speed * 0.12
		passed = 0
		glowGradient.Rotation = (phase * 360) % 360
		decorate(speed >= 1 and phase % 1 or math.sin(phase * 6) * 0.08)
	end)

	local function overlay(z)
		local f = frame(Main, UDim2.fromOffset(8, 54), UDim2.new(1, -16, 1, -62), Neon.bg)
		f.Visible, f.ZIndex, f.Active = false, z, true
		return f
	end
	local gallery, editor = overlay(2100), overlay(2200)

	local search = input(gallery, UDim2.fromOffset(8, 8), UDim2.fromOffset(200, 26), "", "Search theme...")
	local favOnly = false
	local cards = new("ScrollingFrame", { Name = "Cards", Position = UDim2.fromOffset(8, 42), Size = UDim2.new(1, -16, 1, -50),
		BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 4, CanvasSize = UDim2.new() }, gallery)
	local grid = new("UIGridLayout", { CellSize = UDim2.fromOffset(174, 92), CellPadding = UDim2.fromOffset(6, 6),
		SortOrder = Enum.SortOrder.LayoutOrder }, cards)
	connect(grid:GetPropertyChangedSignal("AbsoluteContentSize"), function()
		cards.CanvasSize = UDim2.fromOffset(0, grid.AbsoluteContentSize.Y / math.max(uiScale.Scale, 0.1) + 8)
	end)

	local refresh, openEditor

	local function choose(name)
		local palette = paletteOf(name)
		if not palette then name, palette = "Neon", paletteOf("Neon") end
		cfg.theme = name
		setPalette(palette, true)
		refreshModes()
		if writefile then pcall(writefile, FILE, HttpService:JSONEncode(cfg)) end
		refresh()
	end

	refresh = function()
		for _, c in ipairs(cards:GetChildren()) do
			if c:IsA("TextButton") then c:Destroy() end
		end
		local query = search.Text:lower()
		for index, name in ipairs(names()) do
			if name:lower():find(query, 1, true) and (not favOnly or store.fav[name]) then
				local p = paletteOf(name)
				local card = button(cards, "", UDim2.new(), UDim2.new(), p.bg, function() choose(name) end)
				card.LayoutOrder = index
				new("UIStroke", { Color = name == cfg.theme and p.glow3 or p.stroke, Thickness = name == cfg.theme and 3 or 1,
					ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, card)
				local sample = frame(card, UDim2.fromOffset(6, 24), UDim2.fromOffset(162, 36), p.panel)
				sample.Active = false
				for k, role in ipairs({ "purple", "blue", "panel2", "glow3", "ok", "danger" }) do
					local dot = frame(sample, UDim2.fromOffset(6 + (k - 1) * 26, 8), UDim2.fromOffset(20, 20), p[role])
					dot.Active = false
				end
				local title = label(card, name, UDim2.fromOffset(8, 4), UDim2.fromOffset(136, 18), 11, p.white)
				title.TextTruncate = Enum.TextTruncate.AtEnd
				button(card, store.fav[name] and "★" or "☆", UDim2.fromOffset(148, 2), UDim2.fromOffset(22, 20), p.panel2, function()
					store.fav[name] = not store.fav[name] or nil
					saveThemes()
					refresh()
				end).TextColor3 = p.glow3
				button(card, "EDIT", UDim2.fromOffset(6, 66), UDim2.fromOffset(78, 20), p.purple, function()
					openEditor(name)
				end).TextColor3 = p.white
				if store.custom[name] then
					local armed = false
					local remove
					remove = button(card, "DELETE", UDim2.fromOffset(90, 66), UDim2.fromOffset(78, 20), p.danger, function()
						if not armed then
							armed, remove.Text = true, "CONFIRM?"
							return
						end
						store.custom[name], store.fav[name] = nil, nil
						saveThemes()
						if cfg.theme == name then choose("Neon") else refresh() end
					end)
					remove.TextColor3 = p.white
				end
			end
		end
	end
	search:GetPropertyChangedSignal("Text"):Connect(function() refresh() end)

	local function top(text, x, w, color, action)
		return button(gallery, text, UDim2.fromOffset(x, 8), UDim2.fromOffset(w, 26), color, action)
	end
	local favButton
	favButton = top("★ FAVORITES", 214, 100, nil, function()
		favOnly = not favOnly
		favButton.Text = favOnly and "SHOW ALL" or "★ FAVORITES"
		refresh()
	end)
	top("RANDOM THEME", 320, 108, Neon.blue, function()
		local list = names()
		local at = table.find(list, cfg.theme) or 1
		choose(list[(at - 1 + math.random(1, #list - 1)) % #list + 1])
	end)
	top("RESET THEME", 434, 100, Neon.danger, function() choose("Neon") end)
	top("+ CREATE", 540, 90, Neon.ok, function() openEditor(cfg.theme, true) end)
	top("CLOSE", 636, 90, nil, function() gallery.Visible = false end)

	local draft, draftName, role, before = nil, nil, "purple", nil
	label(editor, "THEME EDITOR", UDim2.fromOffset(12, 8), UDim2.fromOffset(200, 22), 14)
	local roleList = scroller(editor, UDim2.fromOffset(8, 36), UDim2.new(0, 280, 1, -44))
	local nameBox = input(editor, UDim2.fromOffset(300, 36), UDim2.fromOffset(300, 28), "", "Theme name")
	local roleLabel = label(editor, "", UDim2.fromOffset(300, 74), UDim2.fromOffset(300, 20), 12)
	local swatch = frame(editor, UDim2.fromOffset(300, 98), UDim2.fromOffset(90, 30), Color3.new(1, 0, 1))
	swatch:SetAttribute("Glow", 0)
	local hexBox = input(editor, UDim2.fromOffset(398, 98), UDim2.fromOffset(202, 30), "", "#RRGGBB")
	local sliders, roleButtons = {}, {}

	local function show()
		local c = draft[role]
		roleLabel.Text = TITLES[role]
		swatch.BackgroundColor3 = c
		hexBox.Text = "#" .. c:ToHex():upper()
		sliders[1].set(c.R * 255)
		sliders[2].set(c.G * 255)
		sliders[3].set(c.B * 255)
		for key, b in pairs(roleButtons) do
			b.Text = (key == role and "▶  " or "") .. TITLES[key] .. "   #" .. draft[key]:ToHex():upper()
		end
	end

	local pending = false
	local function change(color)
		draft[role] = color
		show()
		if pending then return end
		pending = true
		task.delay(0.1, function()
			pending = false
			if editor.Visible then
				setPalette(draft, false)
				refreshModes()
				show()
			end
		end)
	end

	local sliderPanel = frame(editor, UDim2.fromOffset(300, 138), UDim2.fromOffset(300, 66), Neon.dark)
	for i, channel in ipairs({ "R", "G", "B" }) do
		sliders[i] = slider(sliderPanel, channel, 8 + (i - 1) * 18, 0, 255, 0, function()
			change(rgb(sliders[1].get(), sliders[2].get(), sliders[3].get()))
		end)
	end
	hexBox.FocusLost:Connect(function()
		local ok, color = pcall(Color3.fromHex, hexBox.Text)
		if ok then change(color) else show() end
	end)

	for i, key in ipairs(ROLES) do
		roleButtons[key] = button(roleList, key, UDim2.new(), UDim2.new(1, -6, 0, 24), nil, function()
			role = key
			show()
		end)
		roleButtons[key].LayoutOrder = i
	end

	openEditor = function(name, create)
		local source = paletteOf(name) or paletteOf("Neon")
		draft = table.clone(source)
		before = cfg.theme
		if store.custom[name] and not create then
			draftName = name
		else
			local n = 1
			while store.custom["Custom " .. n] do n += 1 end
			draftName = "Custom " .. n
		end
		nameBox.Text = draftName
		gallery.Visible, editor.Visible = false, true
		setPalette(draft, true)
		show()
	end

	button(editor, "SAVE THEME", UDim2.fromOffset(300, 214), UDim2.fromOffset(146, 34), Neon.ok, function()
		local name = nameBox.Text:gsub("^%s+", ""):gsub("%s+$", "")
		if name == "" then name = draftName end
		for _, p in ipairs(presets) do
			if p[1]:lower() == name:lower() then name = name .. " (my)" end
		end
		local saved = {}
		for _, key in ipairs(ROLES) do saved[key] = draft[key]:ToHex() end
		if store.custom[draftName] and name ~= draftName then
			store.fav[name], store.fav[draftName] = store.fav[draftName], nil
			store.custom[draftName] = nil
		end
		store.custom[name] = saved
		saveThemes()
		editor.Visible, gallery.Visible = false, true
		choose(name)
	end)
	button(editor, "CANCEL", UDim2.fromOffset(454, 214), UDim2.fromOffset(146, 34), Neon.danger, function()
		editor.Visible, gallery.Visible = false, true
		choose(before)
	end)

	local effects = overlay(2050)
	local showEffects
	do
		FX.load(cfg.effect)
		local function make()
			label(effects, "BACKGROUND", UDim2.fromOffset(10, 6), UDim2.fromOffset(110, 26), 13)
			local search = input(effects, UDim2.fromOffset(122, 8), UDim2.fromOffset(150, 24), "", "Search...")
			local favOnly, edit, editing = false, 1, false
			local state = FX.state
			local cards, sliders, controls = {}, {}, {}
			local function options()
				local id = state.slots[edit].id
				state.fx[id] = state.fx[id] or FX.defaults()
				return state.fx[id]
			end
			local function refresh()
				state = FX.state
				edit = math.min(edit, #state.slots)
				local text = search.Text:lower()
				for i, card in ipairs(cards) do
					local active = false
					for _, slot in ipairs(state.slots) do
						if state.enabled and slot.id == card.id then active = true end
					end
					card.frame.Visible = card.name:lower():find(text, 1, true) ~= nil and (not favOnly or state.fav[card.id] == true)
					card.frame.LayoutOrder = (state.fav[card.id] and 0 or 100) + i
					card.stroke.Color = active and Neon.purple or Neon.stroke
					card.stroke.Thickness = active and 2 or 1
					card.select.Text = active and "SELECTED" or "SELECT"
					card.select.BackgroundColor3 = active and Neon.purple or Neon.panel2
					card.star.Text = state.fav[card.id] and "★" or "☆"
				end
				editing = true
				local o = options()
				for key, s in pairs(sliders) do s.set(key == "power" and state.slots[edit].power or o[key]) end
				editing = false
				for _, update in ipairs(controls) do update() end
			end
			local function commit()
				FX.changed()
				refresh()
			end
			local function top(text, x, w, color, fn)
				return button(effects, text, UDim2.fromOffset(x, 8), UDim2.fromOffset(w, 24), color, fn)
			end
			top("★ FAVORITES", 278, 92, nil, function() favOnly = not favOnly refresh() end)
			top("RANDOM BACKGROUND", 376, 130, Neon.blue, function()
				state.slots[edit].id = FX.list[math.random(#FX.list)][1]
				state.enabled = true
				commit()
			end)
			top("DISABLE BACKGROUND", 512, 130, Neon.danger, function() state.enabled = false commit() end)
			top("CLOSE", 648, 88, nil, function() effects.Visible = false end)

			local gridFrame = new("ScrollingFrame", { Name = "Cards", Position = UDim2.fromOffset(8, 40), Size = UDim2.new(0, 396, 1, -48),
				BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3, CanvasSize = UDim2.new(), AutomaticCanvasSize = Enum.AutomaticSize.Y }, effects)
			new("UIGridLayout", { CellSize = UDim2.fromOffset(126, 112), CellPadding = UDim2.fromOffset(5, 5), SortOrder = Enum.SortOrder.LayoutOrder }, gridFrame)
			for i, item in ipairs(FX.list) do
				local f = new("Frame", { BackgroundColor3 = Neon.dark, BorderSizePixel = 0 }, gridFrame)
				corner(f, 8)
				local view = new("Frame", { Position = UDim2.fromOffset(4, 4), Size = UDim2.new(1, -8, 0, 62),
					BackgroundColor3 = Color3.fromRGB(5, 5, 12), BorderSizePixel = 0, ClipsDescendants = true }, f)
				corner(view, 6)
				label(f, item[3] .. "  " .. item[2], UDim2.fromOffset(6, 68), UDim2.new(1, -10, 0, 16), 9)
				local card = { frame = f, view = view, id = item[1], name = item[2], stroke = new("UIStroke", { Color = Neon.stroke }, f) }
				card.select = button(f, "SELECT", UDim2.fromOffset(5, 87), UDim2.new(1, -36, 0, 20), nil, function()
					state.slots[edit].id = card.id
					state.enabled = true
					commit()
				end)
				card.star = button(f, "☆", UDim2.new(1, -27, 0, 87), UDim2.fromOffset(22, 20), nil, function()
					state.fav[card.id] = not state.fav[card.id] or nil
					commit()
				end)
				card.star.TextSize = 13
				cards[i] = card
			end

			local side = new("ScrollingFrame", { Position = UDim2.fromOffset(410, 40), Size = UDim2.new(1, -418, 1, -48),
				BackgroundColor3 = Neon.panel, BorderSizePixel = 0, ScrollBarThickness = 3, CanvasSize = UDim2.fromOffset(0, 690) }, effects)
			corner(side, 8)
			local stage = new("Frame", { Position = UDim2.fromOffset(8, 8), Size = UDim2.new(1, -16, 0, 110),
				BackgroundColor3 = Color3.fromRGB(5, 5, 12), BorderSizePixel = 0, ClipsDescendants = true }, side)
			corner(stage, 6)
			local big = FX.new(stage, "FXPreview", 310, 110, 1)
			local function wide(y, fn, text)
				local b = button(side, "", UDim2.fromOffset(8, y), UDim2.new(1, -16, 0, 22), nil, function() fn() commit() end)
				table.insert(controls, function() b.Text = text() end)
				return b
			end
			local function third(y, i, text, color, fn)
				return button(side, text, UDim2.new((i - 1) / 3, 6, 0, y), UDim2.new(1 / 3, -9, 0, 22), color, fn)
			end
			for i = 1, 3 do
				local b = third(124, i, "", nil, function()
					if not state.slots[i] then
						if #state.slots ~= i - 1 then return end
						state.slots[i] = { id = i == 2 and "dust" or "neon", power = 70 }
					end
					edit = i
					state.enabled = true
					commit()
				end)
				table.insert(controls, function()
					local slot = state.slots[i]
					b.Text = slot and FX.title(slot.id) or "+ EFFECT"
					b.BackgroundColor3 = i == edit and Neon.purple or Neon.panel2
				end)
			end
			wide(150, function()
				if #state.slots > 1 then table.remove(state.slots, edit) edit = 1 end
			end, function() return "REMOVE THIS LAYER" end)
			local names = { { "power", "LAYER %", 0, 100 }, { "speed", "SPEED" }, { "amount", "AMOUNT" }, { "size", "SIZE" }, { "glow", "GLOW" },
				{ "opacity", "OPACITY" }, { "blur", "BLUR" }, { "bright", "BRIGHT" }, { "color", "COLOR" }, { "smooth", "SMOOTH" } }
			for i, item in ipairs(names) do
				local key = item[1]
				local range = FX.limits[key] or { item[3], item[4] }
				sliders[key] = slider(side, item[2], 176 + (i - 1) * 22, range[1], range[2], range[1], function(v)
					if editing then return end
					local target = key == "power" and state.slots[edit] or options()
					if target[key] ~= v then target[key] = v FX.changed() end
				end)
			end
			local function cycle(list, value) return list[(table.find(list, value) or 1) % #list + 1] end
			wide(400, function() options().direction = cycle(FX.directions, options().direction) end,
				function() return "DIRECTION: " .. options().direction end)
			wide(426, function() options().quality = cycle(FX.qualities, options().quality) end,
				function() return "QUALITY: " .. options().quality end)
			wide(452, function() state.perf = cycle({ "AUTO", "ON", "OFF" }, state.perf) end,
				function() return "PERFORMANCE MODE: " .. state.perf end)
			wide(478, function() state.anim = not state.anim end, function() return "ANIMATION: " .. (state.anim and "ON" or "OFF") end)

			local name = input(side, UDim2.fromOffset(8, 510), UDim2.new(1, -16, 0, 22), "", "Profile name")
			local message = label(side, "", UDim2.fromOffset(8, 562), UDim2.new(1, -16, 0, 14), 8, Neon.green)
			local function copy(t) return HttpService:JSONDecode(HttpService:JSONEncode(t)) end
			local function apply(data)
				data.profiles, data.fav = state.profiles, state.fav
				FX.state, edit = FX.sanitize(data), 1
				commit()
			end
			third(536, 1, "SAVE PROFILE", Neon.ok, function()
				if name.Text == "" then message.Text = "Enter a profile name" return end
				state.profiles[name.Text] = copy({ slots = state.slots, fx = state.fx, enabled = state.enabled, anim = state.anim, perf = state.perf })
				message.Text = "Saved: " .. name.Text
				commit()
			end)
			third(536, 2, "LOAD PROFILE", Neon.blue, function()
				local profile = state.profiles[name.Text]
				if profile then apply(copy(profile)) message.Text = "Loaded: " .. name.Text
				else
					local all = {}
					for key in pairs(state.profiles) do table.insert(all, key) end
					table.sort(all)
					message.Text = #all > 0 and "Profiles: " .. table.concat(all, ", ") or "No profiles yet"
				end
			end)
			third(536, 3, "DELETE", Neon.danger, function()
				if state.profiles[name.Text] then state.profiles[name.Text] = nil message.Text = "Deleted" commit() end
			end)
			local box = input(side, UDim2.fromOffset(8, 582), UDim2.new(1, -16, 0, 40), "", "Paste settings here to import")
			box.ClipsDescendants, box.TextWrapped = true, true
			third(628, 1, "EXPORT", nil, function()
				box.Text = HttpService:JSONEncode({ slots = state.slots, fx = state.fx, enabled = state.enabled, anim = state.anim, perf = state.perf })
				if setclipboard then pcall(setclipboard, box.Text) message.Text = "Copied to clipboard" else message.Text = "Copy the text below" end
			end)
			third(628, 2, "IMPORT", nil, function()
				local ok, data = pcall(function() return HttpService:JSONDecode(box.Text) end)
				if ok and type(data) == "table" and type(data.slots) == "table" then apply(data) message.Text = "Imported"
				else message.Text = "Invalid settings text" end
			end)
			third(628, 3, "RESET TO DEFAULT", Neon.danger, function() apply({}) message.Text = "Default settings" end)
			search:GetPropertyChangedSignal("Text"):Connect(refresh)

			local turn = 0
			local function onScreen(card)
				local top, height = gridFrame.AbsolutePosition.Y, gridFrame.AbsoluteSize.Y
				local y = card.frame.AbsolutePosition.Y
				return card.frame.Visible and y + card.frame.AbsoluteSize.Y > top and y < top + height
			end
			local function close()
				big.clear()
				for _, card in ipairs(cards) do
					if card.fx then card.fx.layer:Destroy() card.fx = nil end
				end
			end
			connect(effects:GetPropertyChangedSignal("Visible"), function()
				if not effects.Visible then close() end
			end)
			connect(RunService.Heartbeat, function(dt)
				FX.monitor(dt)
				if not effects.Visible or not Main.Visible then return end
				big.step(dt)
				turn += 1
				local made = false
				for i, card in ipairs(cards) do
					if onScreen(card) then
						if not card.fx and not made then
							made = true
							card.fx = FX.new(card.view, "FXPreview", 118, 62, 1, card.id)
							card.fx.set()
						elseif card.fx and i % 4 == turn % 4 then
							card.fx.step(dt * 4)
						end
					elseif card.fx then
						card.fx.layer:Destroy()
						card.fx = nil
					end
				end
			end)
			return refresh
		end
		showEffects = make()
	end
	connect(RunService.Heartbeat, function(dt)
		if Main.Visible and not effects.Visible then mainFX.step(dt) end
	end)

	local RU = {
		["BLOCK COUNT"] = "БЛОКИ",
		["OBJECTS"] = "ОБЪЕКТЫ",
		["POLYGONS"] = "ПОЛИГОНЫ",
		["TRIANGLES"] = "ТРЕУГОЛЬНИКИ",
		["Build a Boat for Treasure • OBJ Import System"] = "Build a Boat for Treasure • Импорт OBJ",
		["1. IMPORT"] = "1. ИМПОРТ",
		["SELECT OBJ FILE"] = "ВЫБРАТЬ OBJ",
		["File browsing unavailable"] = "Просмотр файлов недоступен",
		["Cannot read files"] = "Не удалось прочитать файлы",
		["No OBJ files found"] = "OBJ файлы не найдены",
		["2. FORMAT"] = "2. РЕЖИМ",
		["Solid"] = "Заливка",
		["Wire"] = "Каркас",
		["Face"] = "Грани",
		["Edges"] = "Рёбра",
		["Scale"] = "Масштаб",
		["Thick"] = "Толщина",
		["3. MATERIAL"] = "3. МАТЕРИАЛ",
		["4. COLOR MODE"] = "4. ЦВЕТ",
		["Static"] = "Один",
		["Rainbow"] = "Радуга",
		["Multi"] = "Мульти",
		["Gradient"] = "Градиент",
		["Random"] = "Случайный",
		["COLOR 1 (START)"] = "ЦВЕТ 1 (НАЧАЛО)",
		["COLOR 2 (END)"] = "ЦВЕТ 2 (КОНЕЦ)",
		["PRESETS"] = "ГОТОВЫЕ ЦВЕТА",
		["ALPHA %"] = "ПРОЗР. %",
		["MULTI GRADIENTS"] = "МУЛЬТИГРАДИЕНТЫ",
		["DIRECTION: BOTTOM → TOP (Y)"] = "НАПРАВЛЕНИЕ: СНИЗУ ВВЕРХ (Y)",
		["DIRECTION: LEFT → RIGHT (X)"] = "НАПРАВЛЕНИЕ: СЛЕВА НАПРАВО (X)",
		["DIRECTION: FRONT → BACK (Z)"] = "НАПРАВЛЕНИЕ: СПЕРЕДИ НАЗАД (Z)",
		["DIRECTION: CENTER → OUT"] = "НАПРАВЛЕНИЕ: ОТ ЦЕНТРА",
		["DETAIL%"] = "ДЕТАЛИ%",
		["LIMIT"] = "ЛИМИТ",
		["off"] = "нет",
		["SIZE X"] = "РАЗМЕР X",
		["MIRROR X"] = "ЗЕРКАЛО X",
		["MIRROR Y"] = "ЗЕРКАЛО Y",
		["MIRROR Z"] = "ЗЕРКАЛО Z",
		["Press PREVIEW to apply"] = "Нажмите ПРЕДПРОСМОТР",
		["SEARCH"] = "ПОИСК",
		["name / owner/repo / URL"] = "название / автор/репозиторий / ссылка",
		["File functions unavailable!"] = "Работа с файлами недоступна!",
		["Download failed or not an OBJ file"] = "Ошибка загрузки или это не OBJ",
		["Repo not found or GitHub limit, try later"] = "Репозиторий не найден или лимит GitHub",
		["No OBJ files in this repo"] = "В репозитории нет OBJ",
		["Nothing found"] = "Ничего не найдено",
		["6. OBJECT EDITOR"] = "6. РЕДАКТОР ОБЪЕКТОВ",
		["Select OBJ sections and assign their block material"] = "Выберите части модели и назначьте блок",
		["Create preview first"] = "Сначала сделайте предпросмотр",
		["Showing selected objects"] = "Показаны выбранные объекты",
		["All parts restored"] = "Все части возвращены",
		["ONLY"] = "ТОЛЬКО",
		["HIDE / UNHIDE"] = "СКРЫТЬ / ПОКАЗАТЬ",
		["Select objects first"] = "Сначала выберите объекты",
		["Hidden: not saved to .build"] = "Скрыто: не попадёт в .build",
		["BUILD NOW"] = "ПОСТРОИТЬ",
		["BUILD FILES"] = "ФАЙЛЫ .BUILD",
		["BUILD"] = "ПОСТРОИТЬ",
		["REFRESH"] = "ОБНОВИТЬ",
		["No file selected"] = "Файл не выбран",
		["Select a .build file"] = "Выберите .build файл",
		["No .build files found"] = "Файлы .build не найдены",
		["Keep all tools until build finishes"] = "Не убирайте инструменты до конца постройки",
		["Done!"] = "Готово!",
		["Objects visible again"] = "Объекты снова видны",
		["DELETE OBJ"] = "УДАЛИТЬ ОБЪЕКТ",
		["Press DELETE OBJ again to confirm"] = "Нажмите ещё раз для удаления",
		["Selected objects deleted"] = "Выбранные объекты удалены",
		["BLOCK FOR SELECTED"] = "БЛОК ДЛЯ ВЫБРАННЫХ",
		["COLOR FOR SELECTED"] = "ЦВЕТ ДЛЯ ВЫБРАННЫХ",
		["SHOW SELECTED"] = "ПОКАЗАТЬ ВЫБРАННЫЕ",
		["SHOW ALL PARTS"] = "ПОКАЗАТЬ ВСЁ",
		["Color applied"] = "Цвет применён",
		["Color reset"] = "Цвет сброшен",
		["SET ALPHA"] = "ПРОЗРАЧН.",
		["RESET"] = "СБРОС",
		["Color and alpha reset"] = "Цвет и прозрачность сброшены",
		["AS COLOR 1 (sliders)"] = "КАК ЦВЕТ 1 (ползунки)",
		["WHITE"] = "БЕЛЫЙ",
		["GRAY"] = "СЕРЫЙ",
		["BLACK"] = "ЧЁРНЫЙ",
		["RED"] = "КРАСНЫЙ",
		["ORANGE"] = "ОРАНЖЕВЫЙ",
		["YELLOW"] = "ЖЁЛТЫЙ",
		["GREEN"] = "ЗЕЛЁНЫЙ",
		["CYAN"] = "ГОЛУБОЙ",
		["BLUE"] = "СИНИЙ",
		["PURPLE"] = "ФИОЛЕТОВЫЙ",
		["PINK"] = "РОЗОВЫЙ",
		["BROWN"] = "КОРИЧНЕВЫЙ",
		["No OBJ faces found"] = "В OBJ нет граней",
		["Preview updated"] = "Предпросмотр обновлён",
		["Already working..."] = "Уже выполняется...",
		["No Character!"] = "Нет персонажа!",
		["Select an OBJ file!"] = "Выберите OBJ файл!",
		["Scale > 0, Thick >= 0.05"] = "Масштаб > 0, толщина >= 0.05",
		["Could not read OBJ file!"] = "Не удалось прочитать OBJ!",
		["Stretch X/Y/Z must be > 0"] = "Размер X/Y/Z должен быть > 0",
		["cancelled"] = "отменено",
		["Cancelled"] = "Отменено",
		["Save name..."] = "Имя сохранения...",
		["Wait for preview..."] = "Дождитесь предпросмотра...",
		["Zone not found!"] = "Зона не найдена!",
		["Zone not found"] = "Зона не найдена",
		["Create preview before saving!"] = "Сначала сделайте предпросмотр!",
		["Enter a model name before saving!"] = "Введите имя модели!",
		["Ready"] = "Готово",
		["7. BUILD"] = "7. ПОСТРОЙКА",
		["SOLID: PRECISE"] = "ЗАЛИВКА: ТОЧНАЯ",
		["SOLID: FAST"] = "ЗАЛИВКА: БЫСТРАЯ",
		["PREVIEW"] = "ПРЕДПРОСМОТР",
		["SAVE .BUILD"] = "СОХРАНИТЬ .BUILD",
		["DELETE"] = "УДАЛИТЬ",
		["Cleared"] = "Очищено",
		["8. MOVE MODEL"] = "8. ПЕРЕМЕЩЕНИЕ",
		["STEP"] = "ШАГ",
		["Preview first!"] = "Сначала предпросмотр!",
		["Invalid STEP!"] = "Неверный шаг!",
		["Model moved!"] = "Модель перемещена!",
		["LEFT"] = "ВЛЕВО",
		["RIGHT"] = "ВПРАВО",
		["UP"] = "ВВЕРХ",
		["DOWN"] = "ВНИЗ",
		["BACK"] = "НАЗАД",
		["FORWARD"] = "ВПЕРЁД",
		["FWD"] = "ВПЕРЁД",
		["9. ROTATE"] = "9. ПОВОРОТ",
		["DEG"] = "ГРАД",
		["Model rotated!"] = "Модель повёрнута!",
		["Rotation reset"] = "Поворот сброшен",
		["Invalid angle!"] = "Неверный угол!",
		["Need Building, Scaling and Painting tools"] = "Нужны инструменты постройки, размера и краски",
		["Blocks folder not found"] = "Папка блоков не найдена",
		["Model is outside your zone: move it"] = "Модель вне вашей зоны: передвиньте",
		["AUTO BUILD"] = "АВТОПОСТРОЙКА",
		["STOP"] = "СТОП",
		["CHECK BLOCKS"] = "ПРОВЕРИТЬ БЛОКИ",
		["Nothing to restore"] = "Нечего возвращать",
		["Restored"] = "Восстановлено",
		["UNDO"] = "ОТМЕНА",
		["REDO"] = "ПОВТОР",
		["MODE: MOVE"] = "РЕЖИМ: ДВИЖЕНИЕ",
		["MODE: ROTATE"] = "РЕЖИМ: ПОВОРОТ",
		["MODE: SELECT"] = "РЕЖИМ: ВЫБОР",
		["Select all"] = "Выбрать всё",
		["TO ZONE"] = "В ЗОНУ",
		["SPIN"] = "КРУТИТЬ",
		["STOP SPIN"] = "НЕ КРУТИТЬ",
		["Too many parts to spin (max 3000)"] = "Слишком много деталей для вращения (макс. 3000)",
		["SETTINGS"] = "НАСТРОЙКИ",
		["ON"] = "ВКЛ",
		["OFF"] = "ВЫКЛ",
		["AUTO"] = "АВТО",
		["DEFAULT"] = "ПО УМОЛЧАНИЮ",
		["THEMES"] = "ТЕМЫ",
		["WINDOW SCALE"] = "МАСШТАБ ОКНА",
		["TEXT SIZE"] = "РАЗМЕР ТЕКСТА",
		["TRANSPARENCY"] = "ПРОЗРАЧНОСТЬ",
		["CORNERS"] = "УГЛЫ",
		["TOOL BUTTONS"] = "КНОПКИ ИНСТРУМЕНТА",
		["Real fire"] = "Настоящий огонь",
		["Magic flame"] = "Магическое пламя",
		["Water drops"] = "Капли воды",
		["Blood"] = "Кровь",
		["Galaxy"] = "Галактика",
		["Pulsar"] = "Пульсар",
		["Snow"] = "Снег",
		["Matrix"] = "Матрица",
		["Lightning"] = "Молнии",
		["Bubbles"] = "Пузыри",
		["Sakura"] = "Сакура",
		["Fireflies"] = "Светлячки",
		["Meteors"] = "Метеоры",
		["Northern lights"] = "Северное сияние",
		["No effect"] = "Без эффекта",
		["BACKGROUND"] = "ФОН",
		["BACKGROUND EFFECTS"] = "ЭФФЕКТЫ ФОНА",
		["EFFECT SPEED"] = "СКОРОСТЬ ЭФФЕКТА",
		["EFFECT DENSITY"] = "ПЛОТНОСТЬ",
		["EFFECT BRIGHTNESS"] = "ЯРКОСТЬ",
		["ANIMATIONS"] = "АНИМАЦИИ",
		["LOCK WINDOW"] = "ЗАКРЕПИТЬ ОКНО",
		["POPUP MESSAGES"] = "УВЕДОМЛЕНИЯ",
		["LANGUAGE"] = "ЯЗЫК",
		["Search theme..."] = "Поиск темы...",
		["EDIT"] = "ИЗМЕНИТЬ",
		["CONFIRM?"] = "ТОЧНО?",
		["★ FAVORITES"] = "★ ИЗБРАННОЕ",
		["SHOW ALL"] = "ПОКАЗАТЬ ВСЕ",
		["RANDOM THEME"] = "СЛУЧАЙНАЯ",
		["RESET THEME"] = "СБРОС ТЕМЫ",
		["+ CREATE"] = "+ СОЗДАТЬ",
		["CLOSE"] = "ЗАКРЫТЬ",
		["THEME EDITOR"] = "РЕДАКТОР ТЕМЫ",
		["Theme name"] = "Название темы",
		["SAVE THEME"] = "СОХРАНИТЬ ТЕМУ",
		["CANCEL"] = "ОТМЕНА",
		["Background"] = "Фон",
		["Panels"] = "Панели",
		["Buttons"] = "Кнопки",
		["Dark panels"] = "Тёмные панели",
		["Input fields"] = "Поля ввода",
		["Borders"] = "Границы",
		["Slider tracks"] = "Дорожки ползунков",
		["Accent"] = "Акцент",
		["Second accent"] = "Второй акцент",
		["Soft buttons"] = "Мягкие кнопки",
		["Deep buttons"] = "Глубокие кнопки",
		["Paint button"] = "Кнопка краски",
		["Build button"] = "Кнопка постройки",
		["Danger buttons"] = "Опасные кнопки",
		["Text"] = "Текст",
		["Muted text"] = "Приглушённый текст",
		["Status"] = "Статус",
		["Glow back"] = "Свечение сзади",
		["Glow middle"] = "Свечение в центре",
		["Glow front"] = "Свечение спереди",
	}
	local PATTERNS = {
		{ "^Placed in zone%. Size: (.+)$", "Поставлено в зону. Размер: %1" },
		{ "^Ready: (%d+) parts, (%d+) skipped, ([%d%.]+)s(.*)$", "Готово: %1 деталей, пропущено %2, %3 с%4" },
		{ "^Over limit: (%d+) parts %(minimum reached%)$", "Выше лимита: %1 деталей (это минимум)" },
		{ "^Limit: (%d+) > (%d+), try (%d+)$", "Лимит: %1 > %2, попытка %3" },
		{ "^Building: (.+)$", "Постройка: %1" },
		{ "^Built: (.+) blocks$", "Построено: %1 блоков" },
		{ "^Stopped: (.+) blocks$", "Остановлено: %1 блоков" },
		{ "^Not enough: (.+)$", "Не хватает: %1" },
		{ "^Server does not place blocks, stopped at (%d+)$", "Сервер не ставит блоки, остановка на %1" },
		{ "^Saved! Parts: (.+)$", "Сохранено! Деталей: %1" },
		{ "^Downloading (.+)%.%.%.$", "Загрузка %1..." },
		{ "^Downloaded: (.+)$", "Загружено: %1" },
		{ "^Searching (.+)%.%.%.$", "Поиск в %1..." },
		{ "^Computing: (.+)$", "Расчёт: %1" },
		{ "^Spawning: (.+)$", "Создание: %1" },
		{ "^Selected objects: (%d+)$", "Выбрано объектов: %1" },
		{ "^Selected: (.+)$", "Выбрано: %1" },
		{ "^Unselected: (.+)$", "Снято: %1" },
		{ "^Object alpha: (.+)%% %(from ALPHA slider%)$", "Прозрачность объекта: %1%% (с ползунка)" },
		{ "^Current: (.+)$", "Сейчас: %1" },
		{ "^MATERIAL: (.+)$", "МАТЕРИАЛ: %1" },
		{ "^BLOCK: (.+)$", "БЛОК: %1" },
		{ "^%[FILE%] (.+)$", "[ФАЙЛ] %1" },
		{ "^%[WEB%] (.+)$", "[СЕТЬ] %1" },
	}
	local function translate(text)
		local exact = RU[text]
		if exact then return exact end
		local title, value = text:match("^([^:]+):  (.*)$")
		if title and RU[title] then return RU[title] .. ":  " .. (RU[value] or value) end
		local mark, role, hex = text:match("^(.-)([%a][%a ]-)   (#%x+)$")
		if role and RU[role] then return mark .. RU[role] .. "   " .. hex end
		local rest = text:match("^Error: (.*)$")
		if rest then return "Ошибка: " .. translate(rest) end
		if text:find("(hidden) ", 1, true) then return (text:gsub("%(hidden%) ", "(скрыт) ", 1)) end
		for _, p in ipairs(PATTERNS) do
			local out, n = text:gsub(p[1], p[2])
			if n > 0 then return out end
		end
		return text
	end

	local source, shown = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
	local hooked = setmetatable({}, { __mode = "k" })

	local function localize(o)
		local prop = o:IsA("TextBox") and "PlaceholderText" or (o:IsA("TextLabel") or o:IsA("TextButton")) and "Text" or nil
		if not prop then return end
		if o:FindFirstAncestor("FX") or o:FindFirstAncestor("FXPreview") then return end
		local function update()
			local now = o[prop]
			if now ~= shown[o] then source[o] = now end
			local original = source[o]
			local result = cfg.lang == "ru" and translate(original) or original
			shown[o] = result
			if result ~= now then
				if result ~= original and prop == "Text" then o.TextWrapped = true end
				o[prop] = result
			end
		end
		if not hooked[o] then
			hooked[o] = true
			o:GetPropertyChangedSignal(prop):Connect(function()
				if o[prop] ~= shown[o] then update() end
			end)
		end
		update()
	end

	local function setLanguage()
		for _, o in ipairs(ScreenGui:GetDescendants()) do localize(o) end
	end

	local function apply()
		Neon.anim = cfg.anim
		local palette = paletteOf(cfg.theme)
		if not palette then cfg.theme, palette = "Neon", paletteOf("Neon") end
		setPalette(palette, true)
		refreshModes()
		Main.Draggable = not cfg.lock
		mainFX.set(cfg.effect, cfg.speed, cfg.density, cfg.bright)
		showEffects()
		for _, o in ipairs(ScreenGui:GetDescendants()) do style(o) end
		local pad = ScreenGui:FindFirstChild("Pad")
		if pad then
			local zoom = pad:FindFirstChildOfClass("UIScale") or new("UIScale", {}, pad)
			zoom.Scale = cfg.pad
			pad.Position = UDim2.new(1, -176 * cfg.pad, 0.5, -44)
		end
		if cfg.scale > 0 then
			autoScale = false
			setUIScale(cfg.scale)
		else
			autoScale = true
			fitUI()
		end
		setLanguage()
	end
	local function save()
		if writefile then pcall(writefile, FILE, HttpService:JSONEncode(cfg)) end
	end
	local panel = frame(Main, UDim2.fromOffset(8, 54), UDim2.new(1, -16, 1, -62), Neon.bg)
	panel.Visible, panel.ZIndex, panel.Active = false, 2000, true
	label(panel, "SETTINGS", UDim2.fromOffset(16, 8), UDim2.fromOffset(200, 22), 14)
	local rows = {}
	local count = {}
	local function option(title, nextValue, text, parent)
		parent = parent or panel
		local i = count[parent] or 0
		count[parent] = i + 1
		local col, row = i % 2, i // 2
		local b
		b = button(parent, "", UDim2.new(col * 0.5, 12, 0, 40 + row * 46), UDim2.new(0.5, -24, 0, 38), nil, function()
			nextValue()
			apply()
			save()
			for _, refresh in ipairs(rows) do refresh() end
		end)
		b.TextSize = 11
		table.insert(rows, function() b.Text = title .. ":  " .. text() end)
	end
	local function cycle(key, list)
		return function()
			local index = table.find(list, cfg[key]) or 1
			cfg[key] = list[index % #list + 1]
		end
	end
	local function toggle(key)
		return function() cfg[key] = not cfg[key] end
	end
	local function onOff(key)
		return function() return cfg[key] and "ON" or "OFF" end
	end
	option("WINDOW SCALE", cycle("scale", { 0, 0.6, 0.75, 0.9, 1, 1.15, 1.3 }),
		function() return cfg.scale == 0 and "AUTO" or math.floor(cfg.scale * 100 + 0.5) .. "%" end)
	option("TEXT SIZE", cycle("text", { 1, 1.15, 1.3 }), function() return math.floor(cfg.text * 100 + 0.5) .. "%" end)
	option("TRANSPARENCY", cycle("alpha", { 0, 15, 30, 50 }), function() return cfg.alpha .. "%" end)
	option("CORNERS", cycle("round", { 0, 6, 12 }), function() return tostring(cfg.round) end)
	option("TOOL BUTTONS", cycle("pad", { 1, 1.25, 1.5 }), function() return math.floor(cfg.pad * 100) .. "%" end)
	option("BACKGROUND", function()
		task.defer(function()
			panel.Visible, effects.Visible = false, true
			showEffects()
		end)
	end, function() return FX.state.enabled and FX.title(FX.state.slots[1].id) or "OFF" end)
	option("ANIMATIONS", toggle("anim"), onOff("anim"))
	option("LOCK WINDOW", toggle("lock"), onOff("lock"))
	option("POPUP MESSAGES", toggle("toast"), onOff("toast"))
	option("RESET", function() cfg = table.clone(defaults) end, function() return "DEFAULT" end)
	option("THEMES", function()
		task.defer(function()
			panel.Visible, gallery.Visible = false, true
			refresh()
		end)
	end, function() return cfg.theme end)
	option("LANGUAGE", function() cfg.lang = cfg.lang == "en" and "ru" or "en" end,
		function() return cfg.lang == "ru" and "Русский" or "English" end)
	local gear = button(Header, "⚙", UDim2.new(1, -80, 0, 9), UDim2.fromOffset(22, 22), nil, function()
		if editor.Visible then
			editor.Visible = false
			choose(before)
		end
		gallery.Visible, effects.Visible = false, false
		panel.Visible = not panel.Visible
		for _, update in ipairs(rows) do update() end
	end)
	gear.TextSize = 14
	-- анимации: выезд окна, появление кнопок по очереди, раскрытие списков
	local function pop(b, from, delay)
		local zoom = b:FindFirstChildOfClass("UIScale")
		if not zoom or not cfg.anim then return end
		zoom.Scale = math.max(from, 0.85)
		TweenService:Create(zoom, TweenInfo.new(0.4, Enum.EasingStyle.Quint, Enum.EasingDirection.Out, 0, false, delay or 0),
			{ Scale = 1 }):Play()
	end
	local function reveal(root)
		local home = root.Position
		root:GetPropertyChangedSignal("Visible"):Connect(function()
			if not root.Visible or not cfg.anim then return end
			root.Position = home + UDim2.fromOffset(0, 26)
			TweenService:Create(root, TweenInfo.new(0.45, Enum.EasingStyle.Quint), { Position = home }):Play()
			local i = 0
			for _, child in ipairs(root:GetDescendants()) do
				if child:IsA("TextButton") then
					i += 1
					pop(child, 0.3, math.min(i, 16) * 0.03)
				end
			end
		end)
	end
	reveal(panel)
	reveal(gallery)
	reveal(editor)
	reveal(effects)
	for _, child in ipairs(panel:GetChildren()) do
		if child:IsA("TextButton") then
			child.MouseButton1Click:Connect(function() pop(child, 0.8) end)
		end
	end
	panel:GetPropertyChangedSignal("Visible"):Connect(function()
		if not cfg.anim then return end
		TweenService:Create(gear, TweenInfo.new(0.4, Enum.EasingStyle.Back), { Rotation = panel.Visible and 180 or 0 }):Play()
	end)
	for _, menu in ipairs({ FileMenu, MaterialMenu, partMenu, colorMenu }) do
		local full = menu.Size
		menu:GetPropertyChangedSignal("Visible"):Connect(function()
			if not menu.Visible or not cfg.anim then return end
			menu.Size = UDim2.new(full.X.Scale, full.X.Offset, 0, 0)
			TweenService:Create(menu, TweenInfo.new(0.25, Enum.EasingStyle.Quint), { Size = full }):Play()
		end)
	end
	local toast = label(ScreenGui, "", UDim2.new(0.5, -170, 0, 52), UDim2.fromOffset(340, 30), 11)
	toast.BackgroundColor3, toast.BackgroundTransparency, toast.Visible = Neon.panel, 0.1, false
	toast.TextXAlignment, toast.TextWrapped = Enum.TextXAlignment.Center, true
	corner(toast, 8)
	local shown = 0
	connect(Status:GetPropertyChangedSignal("Text"), function()
		if not cfg.toast or Main.Visible then return end
		shown += 1
		local mine = shown
		toast.Text, toast.Visible = Status.Text, true
		task.delay(3, function()
			if mine == shown then toast.Visible = false end
		end)
	end)
	connect(ScreenGui.DescendantAdded, function(o)
		task.defer(function()
			style(o)
			shadeButton(o)
			localize(o)
		end)
	end)
	apply()
	for _, refresh in ipairs(rows) do refresh() end
end
do
	local target = uiScale.Scale
	uiScale.Scale = 0
	TweenService:Create(uiScale, TweenInfo.new(0.35, Enum.EasingStyle.Back), { Scale = target }):Play()
end
local function initBuildLoader(statusLabel, bar)
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = workspace
local isMobile = UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
local FOLDER_PATH = "SOPERA_WORKSPACE"
local FOLDER_PREFIX = FOLDER_PATH .. "/"
local selectedPlayer, isBuilding, stopBuild = nil, false, false
local buildStartTime, buildTotalBlocks, shareBlocksOriginal = 0, 0, false
local StatusLabelRef, MiscStatusLabelRef = statusLabel, nil
local InfProgressLabelRef, InfProgressFillRef = nil, nil
local ProgressBarFillRef, DupeInfoLabelRef, DupePercentLabelRef = bar, nil, nil
local function ensureFolder()
    if isfolder and makefolder and not isfolder(FOLDER_PATH) then makefolder(FOLDER_PATH) end
end
local function setStatus(text) statusLabel.Text = text end
local function isSpecialPropBlock(name)
    return name == "Piston" or name == "Hinge" or name == "Bar" or name == "Rope" or name == "Spring"
end
local function safeWaitChild(parent, childName, timeout)
    local started = tick()
    timeout = timeout or 30
    while parent and (tick() - started) < timeout do
        local ok, child = pcall(function()
            return parent:FindFirstChild(childName)
        end)
        if ok and child then return child end
        task.wait(0.05)
    end
    local ok, child = pcall(function()
        return parent and parent:FindFirstChild(childName)
    end)
    if ok then return child end
    return nil
end
local Character = LocalPlayer.Character
while not Character do
    Character = LocalPlayer.Character
    task.wait(0.05)
end
local Settings = {
    previewTransparency = 0.5,
    guiTransparency = 0.15,
    autoPreview = true,
    showBlockCounts = true,
    uiScale = isMobile and 0.72 or 1.0,
    mobileMode = isMobile,
    buildScale = 1.0,
    buildOffsetX = 0,
    buildOffsetY = 3,
    buildOffsetZ = 0,
    infBlockEnabled = false,
    infBlockSlot1 = 2,
    infBlockSlot2 = 3,
    skyHeight = 500,
    primaryColor = Color3.fromRGB(90, 60, 200),
    secondaryColor = Color3.fromRGB(180, 140, 255),
    uiMinimized = false,
    windowPosX = -1,
    windowPosY = -1,
    windowWidth = -1,
    windowHeight = -1,
    replacePosX = -1,
    replacePosY = -1,
    replaceW = -1,
    replaceH = -1,
    paintPosX = -1,
    paintPosY = -1,
    paintW = -1,
    paintH = -1,
    excludedBlocks = {},
    buildSpeed = 0,
    bgMode = "default",
    bgAnim = "grid",
    bgAnimEnabled = true,
    bgAnimAutoColor = true,
    bgAnimColor = Color3.fromRGB(90, 60, 200),
    bgAnimCount = 12,
    bgAnimSpeed = 1.0,
    bgAnimSize = 1.0,
    bgCustomColor = Color3.fromRGB(12, 8, 24),
    blockReplacements = {},
    lang = "en",
}
local BlocksFolder = safeWaitChild(Workspace, "Blocks", 30) or safeWaitChild(Workspace, "Block", 30)
local BlockData = safeWaitChild(LocalPlayer, "Data", 30)
local Character = LocalPlayer.Character or LocalPlayer.CharacterAdded:Wait()
connect(LocalPlayer.CharacterAdded, function(c) Character = c end)
local function getBlockID(blockName)
    local c = BlockData:FindFirstChild(blockName)
    return c and c.Value or 0
end
local function getPlayerZone(player)
    for _, zone in pairs(Workspace:GetChildren()) do
        if zone:FindFirstChild("TeamColor") and zone.TeamColor.Value == player.TeamColor then
            return zone
        end
    end
end
local function cfStr(cf)
    return string.format("%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f,%.4f", cf:GetComponents())
end
local function parseNums(s)
    if type(s) ~= "string" then return {} end
    local r = {}
    for p in s:gmatch("[^,%s]+") do
        local n = tonumber(p)
        if n then table.insert(r, n) end
    end
    return r
end
local function strV3(s)
    if type(s) == "string" then
        local c = {}
        for v in s:gmatch("[^,]+") do table.insert(c, tonumber(v:match("^%s*(.-)%s*$")) or 0) end
        return #c >= 3 and Vector3.new(c[1],c[2],c[3]) or Vector3.new(0,0,0)
    elseif type(s) == "table" then
        local x = tonumber(s[1] or s.X) or 0
        local y = tonumber(s[2] or s.Y) or 0
        local z = tonumber(s[3] or s.Z) or 0
        return Vector3.new(x, y, z)
    end
    return Vector3.new(0,0,0)
end
local function v3Str(v) return string.format("%.4f,%.4f,%.4f", v.X, v.Y, v.Z) end
local function strCF(s)
    if type(s) ~= "string" then return nil end
    local c = {}
    for v in s:gmatch("[^,]+") do
        local n = tonumber(v:match("^%s*(.-)%s*$"))
        if n then table.insert(c, n) end
    end
    if #c >= 12 then return CFrame.new(table.unpack(c)) end
    return nil
end
local function colStr(c) return string.format("%.4f,%.4f,%.4f", c.R, c.G, c.B) end
local function strCol(s)
    if type(s) ~= "string" then return Color3.new(1,1,1) end
    local c = {}
    for v in s:gmatch("[^,]+") do table.insert(c, tonumber(v) or 1) end
    if #c >= 3 then
        local r,g,b = c[1],c[2],c[3]
        if r > 1 or g > 1 or b > 1 then
            r = r/255; g = g/255; b = b/255
        end
        return Color3.new(math.clamp(r,0,1), math.clamp(g,0,1), math.clamp(b,0,1))
    end
    return Color3.new(1,1,1)
end
local function getBlockCF(bi)
    if bi.CFrame then
        if type(bi.CFrame) == "string" then
            local cf = strCF(bi.CFrame)
            if cf then return cf end
        elseif type(bi.CFrame) == "table" and #bi.CFrame >= 12 then
            return CFrame.new(table.unpack(bi.CFrame))
        end
    end
    local posRaw = bi.Position or bi.position or bi.Pos or bi.pos
    local rotRaw = bi.Rotation or bi.rotation or bi.Rot or bi.rot
    if posRaw then
        local pos = strV3(posRaw)
        if rotRaw then
            local r = {}
            if type(rotRaw) == "string" then
                for v in rotRaw:gmatch("[^,]+") do
                    local n = tonumber(v:match("^%s*(.-)%s*$"))
                    if n then table.insert(r, math.rad(n)) end
                end
            elseif type(rotRaw) == "table" then
                for i = 1, 3 do
                    local v = rotRaw[i] or rotRaw[("XYZ"):sub(i,i)]
                    table.insert(r, math.rad(tonumber(v) or 0))
                end
            end
            if #r >= 3 then
                return CFrame.new(pos) * CFrame.Angles(r[1], r[2], r[3])
            end
        end
        return CFrame.new(pos)
    end
    return CFrame.new(0, 0, 0)
end
local function parseColorRGBA(rgba)
    if type(rgba) ~= "table" then return "1.000000, 1.000000, 1.000000" end
    local r = (tonumber(rgba[1]) or 255) / 255
    local g = (tonumber(rgba[2]) or 255) / 255
    local b = (tonumber(rgba[3]) or 255) / 255
    return string.format("%.6f, %.6f, %.6f", math.clamp(r, 0, 1), math.clamp(g, 0, 1), math.clamp(b, 0, 1))
end
local function cloneJsonValue(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for k, v in pairs(value) do
        out[k] = cloneJsonValue(v)
    end
    return out
end
local ASU_MAPPED_KEYS = {
    Position = true, position = true, Pos = true, pos = true,
    Rotation = true, rotation = true, Rot = true, rot = true,
    CFrame = true, cframe = true,
    Size = true, size = true,
    Color = true, color = true, Col = true, col = true,
    Transparency = true, transparency = true,
    ShowShadow = true, showShadow = true,
    Material = true, material = true,
    Text = true, text = true,
    Anchored = true, anchored = true,
    CanCollide = true, canCollide = true,
    BoolValues = true, boolValues = true,
    NumberValues = true, numberValues = true,
    BindTable = true, bindTable = true,
    ID = true, id = true,
    SecondaryPartPosition = true, secondaryPartPosition = true,
    SecondaryPartRotation = true, secondaryPartRotation = true,
    SecCFrame = true, secCFrame = true,
    Stiffness = true, stiffness = true,
    Damping = true, damping = true,
    TargetLength = true, targetLength = true,
    MaxLength = true, maxLength = true,
    MinLength = true, minLength = true,
    Length = true, length = true,
    AngleLimit = true, angleLimit = true,
    MatchRotation = true, matchRotation = true,
    ShowConstraint = true, showConstraint = true,
    ServoTorque = true, servoTorque = true,
    ServoSpeed = true, servoSpeed = true,
    BarLength = true, barLength = true,
    WheelTorque = true, wheelTorque = true,
    MaxForce = true, maxForce = true,
    Speed = true, speed = true,
    WaitDuration = true, waitDuration = true,
    Health = true, health = true,
    ExtendLength = true, extendLength = true,
    LastDirrection = true, lastDirrection = true,
}
local function collectAsuExtras(block)
    local extras = {}
    for k, v in pairs(block) do
        if not ASU_MAPPED_KEYS[k] then
            extras[k] = cloneJsonValue(v)
        end
    end
    if next(extras) then
        return extras
    end
    return nil
end
local function mergePropertyMaps(boolValues, numberValues, extras)
    local outBool = {}
    local outNum = {}
    if type(boolValues) == "table" then
        for k, v in pairs(boolValues) do
            outBool[k] = v
        end
    end
    if type(numberValues) == "table" then
        for k, v in pairs(numberValues) do
            outNum[k] = v
        end
    end
    if type(extras) == "table" then
        for k, v in pairs(extras) do
            local vt = type(v)
            if vt == "boolean" then
                if outBool[k] == nil then
                    outBool[k] = v
                end
            elseif vt == "number" then
                if outNum[k] == nil then
                    outNum[k] = v
                end
            elseif vt == "string" then
                local lower = string.lower(v)
                if outBool[k] == nil and (lower == "true" or lower == "false") then
                    outBool[k] = lower == "true"
                elseif outNum[k] == nil then
                    local n = tonumber(v)
                    if n ~= nil then
                        outNum[k] = n
                    end
                end
            end
        end
    end
    return outBool, outNum
end
local function asuToCF(pos, rot)
    local p = {0,0,0}
    if type(pos) == "string" then
        local v = parseNums(pos)
        if #v >= 3 then p = {v[1],v[2],v[3]} end
    elseif type(pos) == "table" then p = pos end
    local r = {0,0,0}
    if type(rot) == "string" then
        local v = parseNums(rot)
        if #v >= 3 then r = {math.rad(v[1]),math.rad(v[2]),math.rad(v[3])} end
    elseif type(rot) == "table" then
        for i,v in ipairs(rot) do r[i] = math.rad(tonumber(v) or 0) end
    end
    return CFrame.new(p[1] or 0, p[2] or 0, p[3] or 0) * CFrame.Angles(r[1] or 0, r[2] or 0, r[3] or 0)
end
local function convertAsuToPRS(asuData)
    if type(asuData) ~= "table" then return nil end
    local prs = {}
    local entriesById = {}
    local pendingBindTables = {}
    local globalIdCounter = 1
    for blockName, blocks in pairs(asuData) do
        if type(blocks) == "table" then
            prs[blockName] = prs[blockName] or {}
            for _, block in ipairs(blocks) do
                if type(block) == "table" then
                    local pos = block.Position or block.position or block.Pos or block.pos
                    local rot = block.Rotation or block.rotation or block.Rot or block.rot
                    if not pos then continue end
                    local cf
                    if type(pos) == "string" or type(rot) == "string" then
                        cf = asuToCF(tostring(pos), rot and tostring(rot) or "0,0,0")
                    else
                        cf = CFrame.new(
                            (type(pos)=="table") and (pos[1] or pos.X or 0) or 0,
                            (type(pos)=="table") and (pos[2] or pos.Y or 0) or 0,
                            (type(pos)=="table") and (pos[3] or pos.Z or 0) or 0
                        ) * CFrame.Angles(
                            math.rad((type(rot)=="table") and (rot[1] or rot.X or 0) or 0),
                            math.rad((type(rot)=="table") and (rot[2] or rot.Y or 0) or 0),
                            math.rad((type(rot)=="table") and (rot[3] or rot.Z or 0) or 0)
                        )
                    end
                    local sz = block.Size or block.size
                    local col = block.Color or block.color or block.Col or block.col
                    local sizeStr = nil
                    if sz then
                        local sizeVec = Vector3.new(1,1,1)
                        if type(sz) == "string" then
                            local v = parseNums(sz)
                            if #v >= 3 then sizeVec = Vector3.new(v[1],v[2],v[3]) end
                        elseif type(sz) == "table" then
                            sizeVec = Vector3.new(sz[1] or sz.X or 1, sz[2] or sz.Y or 1, sz[3] or sz.Z or 1)
                        elseif type(sz) == "number" then
                            sizeVec = Vector3.new(sz,sz,sz)
                        end
                        sizeStr = v3Str(sizeVec)
                    end
                    local colStr2 = nil
                    if col and type(col) == "string" then
                        local cv = parseNums(col)
                        if #cv >= 3 then
                            local r2,g2,b2 = cv[1],cv[2],cv[3]
                            if r2>1 or g2>1 or b2>1 then r2=r2/255; g2=g2/255; b2=b2/255 end
                            colStr2 = string.format("%.4f,%.4f,%.4f", math.clamp(r2,0,1), math.clamp(g2,0,1), math.clamp(b2,0,1))
                        end
                    end
                    local extras = collectAsuExtras(block)
                    local mergedBoolValues, mergedNumberValues = mergePropertyMaps(block.BoolValues, block.NumberValues, extras)
                    if mergedNumberValues then
                        if mergedNumberValues.LastDirrection ~= nil and mergedNumberValues.LastDirection == nil then
                            mergedNumberValues.LastDirection = mergedNumberValues.LastDirrection
                            mergedNumberValues.LastDirrection = nil
                        end
                    end
                    local assignedId = block.ID or globalIdCounter
                    globalIdCounter = globalIdCounter + 1
                    local entry = {
                        CFrame = cfStr(cf),
                        ID = assignedId,
                        Size = sizeStr,
                        Col = colStr2,
                        Transparency = block.Transparency,
                        Anchored = block.Anchored,
                        CanCollide = block.CanCollide,
                        ShowShadow = block.ShowShadow,
                        ASUExtra = extras,
                        BoolValues = mergedBoolValues,
                        NumberValues = mergedNumberValues,
                    }
                    if block.SecondaryPartPosition then entry.SecondaryPartPosition = tostring(block.SecondaryPartPosition) end
                    if block.SecondaryPartRotation then entry.SecondaryPartRotation = tostring(block.SecondaryPartRotation) end
                    if block.Stiffness ~= nil then entry.Stiffness = block.Stiffness end
                    if block.Damping ~= nil then entry.Damping = block.Damping end
                    if block.TargetLength ~= nil then entry.TargetLength = block.TargetLength end
                    if block.MaxLength ~= nil then entry.MaxLength = block.MaxLength end
                    if block.MinLength ~= nil then entry.MinLength = block.MinLength end
                    if block.Length ~= nil then entry.Length = block.Length end
                    if block.AngleLimit ~= nil then entry.AngleLimit = block.AngleLimit end
                    if block.MatchRotation ~= nil then entry.MatchRotation = block.MatchRotation end
                    if block.ShowConstraint ~= nil then entry.ShowConstraint = block.ShowConstraint end
                    if block.ServoTorque ~= nil then entry.ServoTorque = block.ServoTorque end
                    if block.ServoSpeed ~= nil then entry.ServoSpeed = block.ServoSpeed end
                    if block.BarLength ~= nil then entry.BarLength = block.BarLength end
                    if block.WheelTorque ~= nil then entry.WheelTorque = block.WheelTorque end
                    if block.Text then entry.Text = block.Text end
                    if type(block.BindTable) == "table" then
                        entry.BindTable = cloneJsonValue(block.BindTable)
                        pendingBindTables[#pendingBindTables + 1] = entry.BindTable
                    end
                    if entry.ID ~= nil then
                        entriesById[entry.ID] = entry
                        entriesById[tostring(entry.ID)] = entry
                    end
                    table.insert(prs[blockName], entry)
                end
            end
        end
    end
    for _, bindTable in ipairs(pendingBindTables) do
        for _, row in ipairs(bindTable) do
            if type(row) == "table" then
                local target = entriesById[row[1]] or entriesById[tostring(row[1])]
                local bindName = row[2]
                if target and bindName then
                    target.NumberValues = target.NumberValues or {}
                    target.NumberValues[bindName] = tonumber(row[3]) or row[3]
                end
            end
        end
    end
    return prs
end
local function convertMcLaren(rawData)
    local converted = {}
    local invertedBinds = {}
    local idToKey = {}
    for blockName, blocks in pairs(rawData) do
        if type(blocks) == "table" and #blocks > 0 then
            local arr = {}
            for idx, bi in ipairs(blocks) do
                local entry = {}
                entry.ID = bi.ID
                entry.Transparency = bi.Transparency
                entry.Anchored = bi.Anchored
                entry.CanCollide = bi.CanCollide
                entry.CFrame = bi.CFrame
                entry.Size = bi.Size
                if bi.Color then
                    local hex = tostring(bi.Color):gsub("^#","")
                    local r = tonumber(hex:sub(1,2), 16) or 255
                    local g = tonumber(hex:sub(3,4), 16) or 255
                    local b = tonumber(hex:sub(5,6), 16) or 255
                    entry.Col = string.format("%.6f,%.6f,%.6f", r/255, g/255, b/255)
                end
                if bi.CastShadow ~= nil then
                    entry.ShowShadow = bi.CastShadow
                end
                if bi.MValues and type(bi.MValues) == "table" then
                    local numV, boolV = {}, {}
                    for k, v in pairs(bi.MValues) do
                        if type(v) == "number" then
                            numV[k] = v
                        elseif type(v) == "boolean" then
                            boolV[k] = v
                        else
                            numV[k] = v
                        end
                    end
                    if next(numV) then entry.NumberValues = numV end
                    if next(boolV) then entry.BoolValues = boolV end
                end
                if bi.SecCFrame then
                    entry.SecCFrame = bi.SecCFrame
                end
                local knownKeys = {ID=true, Transparency=true, Anchored=true, CanCollide=true,
                    CFrame=true, Size=true, Color=true, CastShadow=true, Binds=true, MValues=true, SecCFrame=true}
                local extra = {}
                for k, v in pairs(bi) do
                    if not knownKeys[k] then extra[k] = v end
                end
                if next(extra) then entry.ASUExtra = extra end
                arr[#arr+1] = entry
                if bi.ID then
                    idToKey[bi.ID] = {blockName = blockName, idx = idx}
                end
                if bi.Binds and type(bi.Binds) == "table" then
                    for _, bindRow in ipairs(bi.Binds) do
                        if type(bindRow) == "table" and bindRow[1] then
                            local sourceID = bindRow[1]
                            local bindName = bindRow[2]
                            local bindValue = bindRow[3]
                            if not invertedBinds[sourceID] then
                                invertedBinds[sourceID] = {}
                            end
                            local bindEntry = {bi.ID, bindName, bindValue}
                            table.insert(invertedBinds[sourceID], bindEntry)
                        end
                    end
                end
            end
            converted[blockName] = arr
        end
    end
    for sourceID, bindList in pairs(invertedBinds) do
        local key = idToKey[sourceID]
        if key then
            local arr = converted[key.blockName]
            if arr and arr[key.idx] then
                arr[key.idx].BindTable = bindList
            end
        end
    end
    return converted
end
local function loadBuildFromFile(fileName, exactPath)
    ensureFolder()
    local json
    if exactPath and isfile(exactPath) then json = readfile(exactPath) end
    local searchPaths = {FOLDER_PREFIX, FOLDER_PATH .. "/", ""}
    for _, root in ipairs(searchPaths) do
        if json then break end
        local paths = {
            root .. fileName .. ".Build",
            root .. fileName .. ".build",
            root .. fileName .. ".json",
            root .. fileName .. ".bh",
            root .. fileName .. ".BH",
            root .. fileName .. ".txt",
            root .. fileName,
        }
        for _, p in ipairs(paths) do
            if isfile(p) then json = readfile(p) ; break end
        end
        if json then break end
    end
    if not json then return nil, nil end
    json = json:match("^%s*(.-)%s*$") or json
    if json:byte(1) == 0xEF and json:byte(2) == 0xBB and json:byte(3) == 0xBF then
        json = json:sub(4)
    end
    if json:find("BuilderHub") or json:find("%[Build%]") then
        local buildLine = json:match("Build%s*=%s*(%b{})")
        if buildLine then
            local okB, decB = pcall(function() return HttpService:JSONDecode(buildLine) end)
            if okB and decB and decB.b and type(decB.b) == "table" then
                local dataObj = decB.b
                for bn, blist in pairs(dataObj) do
                    if type(blist) == "table" then
                        for _, b in ipairs(blist) do
                            if type(b) == "table" then
                                if b.p then b.Position = b.p end
                                if b.r then b.Rotation = b.r end
                                if b.cl then b.Color = b.cl end
                                if b.sz then b.Size = b.sz end
                                if b.a ~= nil then b.Anchored = b.a end
                                if b.cc ~= nil then b.CanCollide = b.cc end
                                if b.ss ~= nil then b.ShowShadow = b.ss end
                                if b.i then b.ID = b.i end
                                if b.nv then b.NumberValues = b.nv end
                                if b.bd then b.BindTable = b.bd end
                            end
                        end
                    end
                end
                return dataObj, "Asu"
            end
        end
    end
    local ok, dec = pcall(function() return HttpService:JSONDecode(json) end)
    if not ok or not dec then
        local compacted = json:gsub("\r\n", " "):gsub("\n", " "):gsub("\r", " "):gsub("%s+", " ")
        ok, dec = pcall(function() return HttpService:JSONDecode(compacted) end)
    end
    if not ok or not dec then return nil, nil end
    if type(dec) == "table" and dec.Data and type(dec.Data) == "table" and not dec.format then
        local inner = dec.Data
        for _, v in pairs(inner) do
            if type(v) == "table" and #v > 0 and type(v[1]) == "table" then
                local fb = v[1]
                if fb.CFrame and (type(fb.CFrame) == "table" or type(fb.CFrame) == "string") then
                    return convertMcLaren(inner), "BH"
                end
            end
        end
    end
    if type(dec) == "table" and #dec >= 2 then
        local cats, dataObj = dec[1], dec[2]
        if type(cats) == "table" and type(dataObj) == "table" then
            for _, blocks in pairs(dataObj) do
                if type(blocks) == "table" and #blocks > 0 then
                    local fb = blocks[1]
                    if type(fb) == "table" and (fb.Position or fb.position) then
                        return dataObj, "Asu"
                    end
                end
            end
        end
    end
    if dec.format and dec.data then
        if dec.format == "Asu" then
            return dec.data, "Asu"
        end
        return dec.data, dec.format
    end
    if type(dec) == "table" and dec.b and type(dec.b) == "table" and dec.t then
        local dataObj = dec.b
        for _, blocks in pairs(dataObj) do
            if type(blocks) == "table" and #blocks > 0 then
                local fb = blocks[1]
                if type(fb) == "table" and (fb.p or fb.cl or fb.i) then
                    for bn, blist in pairs(dataObj) do
                        if type(blist) == "table" then
                            for _, b in ipairs(blist) do
                                if type(b) == "table" then
                                    if b.p then b.Position = b.p end
                                    if b.r then b.Rotation = b.r end
                                    if b.cl then b.Color = b.cl end
                                    if b.sz then b.Size = b.sz end
                                    if b.a ~= nil then b.Anchored = b.a end
                                    if b.cc ~= nil then b.CanCollide = b.cc end
                                    if b.ss ~= nil then b.ShowShadow = b.ss end
                                    if b.i then b.ID = b.i end
                                    if b.nv then b.NumberValues = b.nv end
                                    if b.sv then
                                        b.StringValues = b.sv
                                        if b.sv.ActionName then
                                            b.NumberValues = b.NumberValues or {}
                                        end
                                    end
                                    if b.bd then b.BindTable = b.bd end
                                end
                            end
                        end
                    end
                    return dataObj, "Asu"
                end
            end
        end
    end
    if type(dec) == "table" and not dec.format and #dec == 0 then
        local hasBlockData = false
        for _, v in pairs(dec) do
            if type(v) == "table" and #v > 0 and type(v[1]) == "table" then
                hasBlockData = true
                local fb = v[1]
                if fb.CFrame and type(fb.CFrame) == "string" then
                    return dec, "PRS"
                end
                if fb.CFrame and type(fb.CFrame) == "table" then
                    for _, blocks in pairs(dec) do
                        if type(blocks) == "table" then
                            for _, b in ipairs(blocks) do
                                if type(b) == "table" then
                                    if type(b.Size) == "table" then
                                        b.Size = table.concat({b.Size[1], b.Size[2], b.Size[3]}, ", ")
                                    end
                                    if b.MValues and type(b.MValues) == "table" then
                                        local mv_num, mv_bool = {}, {}
                                        for mk, mv in pairs(b.MValues) do
                                            if type(mv) == "boolean" then
                                                mv_bool[mk] = mv
                                            else
                                                mv_num[mk] = mv
                                            end
                                        end
                                        if next(mv_num) then b.NumberValues = mv_num end
                                        if next(mv_bool) then b.BoolValues = mv_bool end
                                    end
                                    if b.Binds then b.BindTable = b.Binds end
                                    if b.CastShadow ~= nil then b.ShowShadow = b.CastShadow end
                                end
                            end
                        end
                    end
                    return dec, "PRS"
                end
                if fb.Position or fb.position or fb.Pos or fb.pos then
                    return dec, "Asu"
                end
            end
        end
        if hasBlockData then
            return dec, "Asu"
        end
    end
    return dec, "PRS"
end
local _buildFilesCache = nil
local _buildFilesCacheTime = 0
local function equipAllTools()
    local ch = Character or LocalPlayer.Character
    if not ch or not LocalPlayer:FindFirstChild("Backpack") then return end
    local buildToolNames = {"BuildingTool", "PaintingTool", "PropertiesTool", "ScalingTool", "DeleteTool", "TrowelTool", "BindTool"}
    for _, tool in pairs(LocalPlayer.Backpack:GetChildren()) do
        if tool:IsA("Tool") then
            local isBuild = false
            for _, bn in ipairs(buildToolNames) do
                if tool.Name == bn then isBuild = true; break end
            end
            if isBuild then
                pcall(function() tool.Parent = ch end)
            end
        end
    end
    task.wait(0.03)
    for _, tool in pairs(ch:GetChildren()) do
        if tool:IsA("Tool") then
            pcall(function() tool:Activate() end)
        end
    end
end
local function calcSlots(sz)
    if not sz then return 1 end
    local vol = sz.X * sz.Y * sz.Z
    return math.max(1, math.ceil(vol / 8))
end
local function isRegularBlock(blockName)
    return blockName:sub(-5) == "Block"
end
local function buildDataToFlat(buildData, myZone)
    local regularFlat = {}
    local funcFlat = {}
    local sc = Settings.buildScale
    local off = Vector3.new(Settings.buildOffsetX, Settings.buildOffsetY, Settings.buildOffsetZ)
    local BASE_SKY = Settings.skyHeight or 500
    for blockName, blocks in pairs(buildData) do
        if Settings.excludedBlocks[blockName] then continue end
        local effectiveName = blockName
        if Settings.blockReplacements and Settings.blockReplacements[blockName] then
            effectiveName = Settings.blockReplacements[blockName]
        end
        local regular = isRegularBlock(effectiveName)
        for _, bi in pairs(blocks) do
            local relCF = getBlockCF(bi)
            local pos = (relCF.Position * sc) + off
            local scaledCF = CFrame.new(pos) * (relCF - relCF.Position)
            local worldCF = myZone.CFrame:ToWorldSpace(scaledCF)
            local hasSz = bi.Size ~= nil and bi.Size ~= ""
            local sz = hasSz and (strV3(bi.Size) * sc) or nil
            local hasCo = bi.Col ~= nil and bi.Col ~= ""
            local col = hasCo and strCol(bi.Col) or nil
            local mergedBoolValues, mergedNumberValues = mergePropertyMaps(bi.BoolValues, bi.NumberValues, bi.ASUExtra)
            local entry = {
                Name = effectiveName,
                ID = bi.ID,
                worldCF = worldCF,
                skyWorldCF = nil,
                Relative = myZone,
                Size = sz,
                Col = col,
                hasSz = hasSz,
                hasCo = hasCo,
                isRegular = regular,
                slotCount = regular and calcSlots(sz) or 1,
                Transparency = bi.Transparency,
                Anchored = bi.Anchored,
                CanCollide = bi.CanCollide,
                ShowShadow = bi.ShowShadow,
                BoolValues = mergedBoolValues,
                NumberValues = mergedNumberValues,
                BindTable = bi.BindTable,
                ASUExtra = bi.ASUExtra,
                IsTwoPart = (bi.SecondaryPartPosition ~= nil
                    or (bi.ASUExtra and bi.ASUExtra.SecondaryPartPosition ~= nil)
                    or (bi.SecCFrame ~= nil)
                    or (bi.ASUExtra and bi.ASUExtra.SecCFrame ~= nil)),
                SecondaryWorldCF = nil,
            }
            if entry.IsTwoPart then
                local rawSecCF = bi.SecCFrame or (bi.ASUExtra and bi.ASUExtra.SecCFrame)
                if rawSecCF and type(rawSecCF) == "table" and #rawSecCF >= 12 then
                    local secRelCF = CFrame.new(table.unpack(rawSecCF))
                    local secPos = secRelCF.Position
                    local scaledSecPos = Vector3.new(secPos.X * sc, secPos.Y * sc, secPos.Z * sc) + off
                    local secRotCF = secRelCF - secRelCF.Position
                    local secWorldCF = CFrame.new(scaledSecPos) * secRotCF
                    entry.SecondaryWorldCF = myZone.CFrame:ToWorldSpace(secWorldCF)
                else
                    local rawSecPos = bi.SecondaryPartPosition or (bi.ASUExtra and bi.ASUExtra.SecondaryPartPosition)
                    local secPos = parseNums(rawSecPos)
                    local secPosV = #secPos >= 3 and Vector3.new(secPos[1]*sc, secPos[2]*sc, secPos[3]*sc) + off or Vector3.zero
                    local ppRotCF = relCF - relCF.Position
                    local secCF = CFrame.new(secPosV) * ppRotCF
                    entry.SecondaryWorldCF = myZone.CFrame:ToWorldSpace(secCF)
                end
                entry.SpringProps = {}
                local extra = bi.ASUExtra or {}
                local numV = bi.NumberValues or {}
                local function getProp(k)
                    if bi[k] ~= nil then return bi[k] end
                    if numV[k] ~= nil then return numV[k] end
                    if extra[k] ~= nil then return extra[k] end
                    return nil
                end
                local stiff = getProp("Stiffness")
                if stiff then entry.SpringProps.Stiffness = tostring(stiff) end
                local damp = getProp("Damping")
                if damp then entry.SpringProps.Damping = tostring(damp) end
                local tl = getProp("TargetLength")
                if tl then entry.SpringProps.TargetLength = tostring(tl) end
                local mxl = getProp("MaxLength")
                if mxl then entry.SpringProps.MaxLength = tostring(mxl) end
                local mnl = getProp("MinLength")
                if mnl then entry.SpringProps.MinLength = tostring(mnl) end
                local ln = getProp("Length")
                if ln then entry.SpringProps.Length = tostring(ln) end
                local al = getProp("AngleLimit")
                if al then entry.SpringProps.AngleLimit = tostring(al) end
                local mr = getProp("MatchRotation")
                if mr ~= nil then entry.SpringProps.MatchRotation = mr end
                local sc2 = getProp("ShowConstraint")
                if sc2 ~= nil then entry.SpringProps.ShowConstraint = sc2 end
            end
            if regular then
                regularFlat[#regularFlat+1] = entry
            else
                entry.skyWorldCF = worldCF
                funcFlat[#funcFlat+1] = entry
            end
        end
    end
    local AREA = 25
    local HALF = AREA / 2
    local SPACING = 3
    local COLS = math.floor(AREA / SPACING)
    local PER_LAYER = COLS * COLS
    local cx = myZone.Position.X
    local cz = myZone.Position.Z
    local startY = myZone.Position.Y + 20
    for i, v in ipairs(regularFlat) do
        local idx = i - 1
        local layer = math.floor(idx / PER_LAYER)
        local inLayer = idx % PER_LAYER
        local col = inLayer % COLS
        local row = math.floor(inLayer / COLS)
        local x = cx - HALF + col * SPACING + math.random(0, 1)
        local z = cz - HALF + row * SPACING + math.random(0, 1)
        local y = startY + layer * SPACING
        v.skyWorldCF = CFrame.new(x, y, z) * (v.worldCF - v.worldCF.Position)
    end
    local flat = {}
    for _, v in ipairs(regularFlat) do flat[#flat+1] = v end
    for _, v in ipairs(funcFlat) do flat[#flat+1] = v end
    return flat
end
local BLOCKED_PROPS = {Health=true, LastGlobalTick=true, Anchored=true}
local function applyNumberValues(b, numVals, propRF)
    if not numVals or not b or type(numVals) ~= "table" then return end
    for propName, propVal in pairs(numVals) do
        if BLOCKED_PROPS[propName] then continue end
        local remotePropName = propName
        if b.Name == "Piston" and propName == "ExtendLength" then
            remotePropName = "Piston length"
        elseif b.Name == "Piston" and propName == "Speed" then
            remotePropName = "Piston speed"
        elseif b.Name == "Piston" and propName == "LastDirection" then
            remotePropName = "Piston direction"
        elseif b.Name == "Servo" and propName == "Angle" then
            remotePropName = "Servo angle"
        elseif b.Name == "Servo" and propName == "Speed" then
            remotePropName = "Servo speed"
        elseif b.Name == "JetTurbine" and propName == "Speed" then
            remotePropName = "Jet speed"
        elseif b.Name == "JetTurbine" and (propName == "Force" or propName == "JetForce" or propName == "MaxForce") then
            remotePropName = "Jet force"
        elseif b.Name == "Motor" and propName == "MaxSpeed" then
            remotePropName = "Max speed"
        elseif b.Name == "Motor" and propName == "WheelTorque" then
            remotePropName = "Wheel torque"
        elseif b.Name == "Motor" and propName == "ReverseSpin" then
            remotePropName = "Reverse spin"
        end
        local numericVal = tonumber(propVal)
        if numericVal == nil and type(propVal) == "boolean" then
            numericVal = propVal and 1 or 0
        end
        if numericVal == nil then numericVal = 0 end
        pcall(function()
            for _, target in ipairs({b, b.PPart}) do
                if target then
                    local pv = target:FindFirstChild(propName) or target:FindFirstChild(propName, true)
                    if not pv and remotePropName ~= propName then
                        pv = target:FindFirstChild(remotePropName) or target:FindFirstChild(remotePropName, true)
                    end
                    if pv then
                        if pv:IsA("NumberValue") or pv:IsA("IntValue") then
                            pv.Value = numericVal
                        elseif pv:IsA("BoolValue") then
                            pv.Value = numericVal ~= 0
                        end
                    end
                end
            end
        end)
        if propRF then
            task.spawn(function() pcall(function() propRF:InvokeServer(remotePropName, {b}, tostring(numericVal)) end) end)
        end
    end
end
local PROP_TIMEOUT = 0.5
local function invokeWithTimeout(rf, args, timeout)
    if not rf then return false end
    local done = false
    local ok = false
    task.spawn(function()
        ok = pcall(function() rf:InvokeServer(unpack(args)) end)
        done = true
    end)
    local t0 = tick()
    while not done and tick() - t0 < (timeout or PROP_TIMEOUT) do
        task.wait(0.05)
        if stopBuild then return false end
    end
    return ok
end
local function firePropertyRF(propRF, ...)
    if not propRF then return false end
    local args = {...}
    task.spawn(function() pcall(function() propRF:InvokeServer(unpack(args)) end) end)
    return true
end
local function activateButtonBlock(buttonBlock, pistonBlock)
    if not buttonBlock then return false end
    local inputLocalScript = ReplicatedStorage:FindFirstChild("InputLocalScript")
    if not inputLocalScript then return false end
    local queueRF = inputLocalScript:FindFirstChild("QueueBlocksRequest")
    if not queueRF then return false end
    local currentChar = LocalPlayer.Character or Character
    if not currentChar then return false end
    local args = {
        {
            pistonBlock or buttonBlock,
            true,
            false,
            buttonBlock,
            currentChar,
            true,
            false,
            true,
            true,
            false
        }
    }
    return pcall(function()
        queueRF:FireServer(args)
    end)
end
local function activatePistonViaQueue(pistonBlock, buttonBlock)
    if not pistonBlock then return false end
    local currentChar = LocalPlayer.Character or Character
    if not currentChar then return false end
    local inputLocalScript = ReplicatedStorage:FindFirstChild("InputLocalScript")
    if not inputLocalScript then return false end
    local queueRF = inputLocalScript:FindFirstChild("QueueBlocksRequest")
    if not queueRF then return false end
    local args = {
        {
            pistonBlock,
            true,
            false,
            buttonBlock or false,
            currentChar,
            true,
            false,
            true,
            true,
            false
        }
    }
    return pcall(function()
        queueRF:FireServer(args)
    end)
end
local function getPropertiesRF()
    local backpack = LocalPlayer:FindFirstChild("Backpack")
    local propTool = (Character and Character:FindFirstChild("PropertiesTool")) or (backpack and backpack:FindFirstChild("PropertiesTool"))
    if not propTool then
        equipAllTools()
        propTool = (Character and Character:FindFirstChild("PropertiesTool")) or (backpack and backpack:FindFirstChild("PropertiesTool"))
    end
    return propTool and propTool:FindFirstChild("SetPropertieRF")
end
local function getEntrySizeVector(v)
    if not v then return nil end
    local raw = v.Size or v.size
    if typeof(raw) == "Vector3" then return raw end
    if type(raw) == "table" then
        return Vector3.new(tonumber(raw[1]) or 0, tonumber(raw[2]) or 0, tonumber(raw[3]) or 0)
    end
    if type(raw) == "string" then
        local nums = parseNums(raw)
        if #nums >= 3 then return Vector3.new(nums[1], nums[2], nums[3]) end
    end
    return nil
end
local function shouldLegacySwitch(entry)
    if not entry or not entry.block or not entry.v or entry.block.Name ~= "Switch" then return false end
    local bv = entry.v.BoolValues
    if bv and bv.Legacy == false then return false end
    return true
end
local function applyLegacySwitches(styledList, propRF)
    propRF = propRF or getPropertiesRF()
    if not propRF then return 0 end
    local targets = {}
    for _, entry in ipairs(styledList or {}) do
        if shouldLegacySwitch(entry) then
            targets[#targets + 1] = entry.block
        end
    end
    if #targets == 0 then return 0 end
    for i = 1, #targets, 40 do
        local chunk = {}
        for j = i, math.min(i + 39, #targets) do chunk[#chunk + 1] = targets[j] end
        pcall(function() propRF:InvokeServer("Legacy", chunk) end)
        task.wait(0.05)
    end
    return #targets
end
local function applyBoolValues(b, boolVals, propRF)
    if not boolVals or not b or type(boolVals) ~= "table" then return end
    for propName, propVal in pairs(boolVals) do
        if BLOCKED_PROPS[propName] then continue end
        local desired = propVal == true
        local currentValue = nil
        pcall(function()
            for _, target in ipairs({b, b.PPart}) do
                if target then
                    local pv = target:FindFirstChild(propName) or target:FindFirstChild(propName, true)
                    if pv and pv:IsA("BoolValue") then
                        if currentValue == nil then currentValue = pv.Value end
                    end
                end
            end
        end)
        local needToggle = false
        if currentValue == nil then
            needToggle = desired
        else
            needToggle = currentValue ~= desired
        end
        if propRF and needToggle then
            firePropertyRF(propRF, propName, {b})
        end
    end
end
local TRANSPARENCY_STEPS = {0, 0.25, 0.5, 0.75, 1}
local function getTransparencyStepIndex(value)
    local bestIndex = 1
    local bestDiff = math.huge
    for i, stepValue in ipairs(TRANSPARENCY_STEPS) do
        local diff = math.abs((tonumber(value) or 0) - stepValue)
        if diff < bestDiff then
            bestDiff = diff
            bestIndex = i
        end
    end
    return bestIndex
end
local function setBlockProperties(b, v, propRF, skipTransp)
    if not b or not b:FindFirstChild("PPart") then return end
    if not propRF then
        equipAllTools()
        local propTool = Character:FindFirstChild("PropertiesTool")
        propRF = propTool and propTool:FindFirstChild("SetPropertieRF")
        if not propRF then return end
    end
    if v.Transparency ~= nil and not skipTransp then
        local transparency = tonumber(v.Transparency)
        if transparency then
            transparency = math.clamp(transparency, 0, 1)
            if propRF then
                firePropertyRF(propRF, "Transparency", {b}, tostring(math.floor(transparency * 100 + 0.5)))
            end
        end
    end
    if v.CanCollide ~= nil and not isSpecialPropBlock(b.Name) then
        if propRF and b.PPart.CanCollide ~= (v.CanCollide == true) then firePropertyRF(propRF, "Collision", {b}) end
    end
    if v.ShowShadow ~= nil then
        if propRF and b.PPart.CastShadow ~= (v.ShowShadow == true) then firePropertyRF(propRF, "Cast shadow", {b}) end
    end
    applyBoolValues(b, v.BoolValues, propRF)
    applyNumberValues(b, v.NumberValues, propRF)
end
local function isMoveWeldBlock(name)
    return name == "Piston" or name == "Hinge"
end
local function isRotateConstraintBlock(name)
    return name == "Bar" or name == "Rope" or name == "Spring"
end
local function pasteBuild(buildData, statusCb, zoneOverride)
    if not buildData or isBuilding then return false end
    isBuilding = true
    stopBuild = false
    local teamLeaderName = nil
    local isTeamLeader = false
    pcall(function()
        local myTeam = LocalPlayer.Team
        if myTeam then
            local tlObj = myTeam:FindFirstChild("TeamLeader")
            if tlObj then
                teamLeaderName = tlObj.Value and tostring(tlObj.Value) or tostring(tlObj.Value)
                if not teamLeaderName or teamLeaderName == "" then
                    pcall(function()
                        teamLeaderName = tlObj.Value.Name
                    end)
                end
                isTeamLeader = (teamLeaderName == LocalPlayer.Name)
            end
        end
    end)
    shareBlocksOriginal = false
    pcall(function()
        local settingsFolder = LocalPlayer:FindFirstChild("Settings")
        if settingsFolder then
            local sbVal = settingsFolder:FindFirstChild("ShareBlocks")
            if sbVal then
                shareBlocksOriginal = (sbVal.Value == true)
            end
        end
    end)
    local shareBlocks = shareBlocksOriginal
    pcall(function()
        local settingsFolder = LocalPlayer:FindFirstChild("Settings")
        if settingsFolder then
            local sbVal = settingsFolder:FindFirstChild("ShareBlocks")
            if sbVal then
                shareBlocks = (sbVal.Value == true)
            end
        end
    end)
    if isTeamLeader and not shareBlocks then
        shareBlocks = true
        pcall(function()
            local settingsFolder = LocalPlayer:FindFirstChild("Settings")
            if not settingsFolder then
                settingsFolder = Instance.new("Folder")
                settingsFolder.Name = "Settings"
                settingsFolder.Parent = LocalPlayer
            end
            local sbVal = settingsFolder:FindFirstChild("ShareBlocks")
            if not sbVal then
                sbVal = Instance.new("BoolValue")
                sbVal.Name = "ShareBlocks"
                sbVal.Parent = settingsFolder
            end
            sbVal.Value = true
        end)
    end
    local buildTargetName = LocalPlayer.Name
    if not isTeamLeader and shareBlocks and teamLeaderName then
        buildTargetName = teamLeaderName
    end
    buildStartTime = tick()
    local myZone = zoneOverride or getPlayerZone(LocalPlayer)
    if not myZone then isBuilding = false ; return false end
    local flat = buildDataToFlat(buildData, myZone)
    local total = #flat
    buildTotalBlocks = total
    if total == 0 then isBuilding = false ; return false end
    local folder = BlocksFolder:FindFirstChild(buildTargetName)
    if not folder then
        folder = Instance.new("Folder")
        folder.Name = buildTargetName
        folder.Parent = BlocksFolder
    end
    equipAllTools()
    local placeTool = Character:FindFirstChild("BuildingTool")
    local scaleTool = Character:FindFirstChild("ScalingTool")
    local paintTool = Character:FindFirstChild("PaintingTool")
    local deleteTool = Character:FindFirstChild("DeleteTool") or Character:FindFirstChild("DeletingTool")
    local bindTool = Character:FindFirstChild("BindTool")
    local function updProg(msg, pct)
        if statusCb then statusCb(msg, pct) end
        local safePct = math.clamp(tonumber(pct) or 0, 0, 100)
        local pctInt = math.floor(safePct + 0.5)
        if StatusLabelRef then
            StatusLabelRef.Text = "  " .. tostring(msg or "")
        end
        if ProgressBarFillRef then
            TweenService:Create(ProgressBarFillRef, TweenInfo.new(0.12), {Size = UDim2.new(safePct / 100, 0, 1, 0)}):Play()
        end
        if DupePercentLabelRef then
            DupePercentLabelRef.Text = pctInt .. "%"
        end
        if DupeInfoLabelRef then
            local remaining = math.max(0, math.floor(buildTotalBlocks * (100 - safePct) / 100))
            local elapsed = buildStartTime > 0 and (tick() - buildStartTime) or 0
            local etaStr = ""
            if safePct > 2 and elapsed > 1 then
                local totalEst = elapsed / (safePct / 100)
                local eta = math.max(0, totalEst - elapsed)
                if eta >= 60 then
                    etaStr = string.format(" | ETA %dm %ds", math.floor(eta/60), math.floor(eta % 60))
                else
                    etaStr = string.format(" | ETA %ds", math.floor(eta))
                end
            end
            DupeInfoLabelRef.Text = "  " .. tostring(msg or "") .. "  |  " .. remaining .. " left" .. etaStr
        end
        if InfProgressLabelRef and InfProgressFillRef then
            local isInf = tostring(msg or ""):sub(1, 3) == "INF"
            InfProgressLabelRef.Visible = isInf
            InfProgressFillRef.Parent.Visible = isInf
            if isInf then
                InfProgressLabelRef.Text = string.format("INF %d%%", pctInt)
                TweenService:Create(InfProgressFillRef, TweenInfo.new(0.08), {Size = UDim2.new(safePct / 100, 0, 1, 0)}):Play()
            end
        end
    end
    local function waitForN(minN, maxWait)
        local t0 = tick()
        local lastN, sameFor = 0, 0
        local stableNeed = minN > 200 and 0.4 or 0.6
        repeat
            task.wait(0.15)
            local n = #folder:GetChildren()
            if n == lastN then sameFor = sameFor + 0.15 else sameFor = 0 end
            lastN = n
        until (lastN >= minN and sameFor >= stableNeed) or tick()-t0 > maxWait or stopBuild
        return lastN
    end
    local function findNearest(name, skyPos, list, used)
        local best, bestD = nil, math.huge
        for _, b in ipairs(list) do
            if b and b.Parent and not used[b] and b.Name == name then
                local ppart = b:FindFirstChild("PPart")
                if ppart and ppart.Parent then
                    local d = (ppart.Position - skyPos).Magnitude
                    if d < bestD then bestD = d ; best = b end
                end
            end
        end
        if best then used[best] = true end
        return best
    end
    local placeRF = placeTool and placeTool:FindFirstChild("RF")
    local scaleRF = scaleTool and scaleTool:FindFirstChild("RF")
    local function forceAnchorBlocks(baseList)
        if not propertiesRF then return end
        local needAnchor = {}
        for _, b in ipairs(baseList) do
            if b and b:FindFirstChild("PPart") and not b.PPart.Anchored then
                needAnchor[#needAnchor+1] = b
            end
        end
        if #needAnchor > 0 then
            local batchSize = 50
            for i = 1, #needAnchor, batchSize do
                local batch = {}
                for j = i, math.min(i + batchSize - 1, #needAnchor) do
                    batch[#batch+1] = needAnchor[j]
                end
                pcall(function() propertiesRF:InvokeServer("Anchored", batch) end)
                if i + batchSize <= #needAnchor then task.wait(0.03) end
            end
        end
    end
    local paintRF = (paintTool and paintTool:FindFirstChild("RF"))
        or (LocalPlayer.Backpack:FindFirstChild("PaintingTool") and LocalPlayer.Backpack.PaintingTool:FindFirstChild("RF"))
    local deleteRF = deleteTool and deleteTool:FindFirstChild("RF")
    local propertiesTool = Character:FindFirstChild("PropertiesTool")
    local propertiesRF = propertiesTool and propertiesTool:FindFirstChild("SetPropertieRF")
    local bindRF = bindTool and bindTool:FindFirstChild("RF")
    local placedById = {}
    local function fireScale(b, sz, cf)
        if not scaleRF or not b then return end
        task.spawn(function()
            pcall(function() scaleRF:InvokeServer(b, sz, cf) end)
        end)
    end
    local function fastPlace(v)
        if not placeRF then return end
        task.spawn(function()
            pcall(function()
                if v.IsTwoPart and v.SecondaryWorldCF then
                    placeRF:InvokeServer(
                        v.Name, getBlockID(v.Name), v.Relative,
                        v.Relative.CFrame:ToObjectSpace(v.skyWorldCF),
                        true,
                        v.SecondaryWorldCF,
                        v.skyWorldCF
                    )
                else
                    placeRF:InvokeServer(
                        v.Name, getBlockID(v.Name), v.Relative,
                        v.Relative.CFrame:ToObjectSpace(v.skyWorldCF),
                        true
                    )
                end
            end)
        end)
    end
    local function fastRescale(b, cf, sz)
        if not b or not b:FindFirstChild("PPart") then return false end
        pcall(function()
            b.PPart.Size = sz
            b.PPart.CFrame = cf
        end)
        if scaleRF then
            fireScale(b, sz, cf)
            return true
        end
        return false
    end
    local function batchPaintSync(pairs_list)
        if not paintRF or #pairs_list == 0 then return end
        task.spawn(function()
            pcall(function() paintRF:InvokeServer(pairs_list) end)
            task.wait(0.5)
            for _, pair in ipairs(pairs_list) do
                local b = pair[1]
                local col = pair[2]
                if b and b.Parent and col then
                    local c3 = strCol(tostring(col))
                    pcall(function()
                        for _, desc in ipairs(b:GetDescendants()) do
                            if desc:IsA("Decal") then
                                desc.Color3 = c3
                            end
                        end
                    end)
                end
            end
        end)
    end
    local function fastMove(b, cf)
        if not b or not b:FindFirstChild("PPart") then return end
        pcall(function() b.PPart.CFrame = cf end)
        if scaleRF then
            fireScale(b, b.PPart.Size, cf)
        end
    end
        local PLACE_BATCH = 60
    local STYLE_BATCH = 90
    local MOVE_BATCH = 90
    local function runPlacePhase(subset, label, p0, p1)
            local BATCH = 60
            local delayTime = Settings.buildSpeed > 0 and Settings.buildSpeed * 0.01 or 0
            for i = 1, #subset do
                    if stopBuild then break end
                    fastPlace(subset[i])
                    if delayTime > 0 and i % BATCH == 0 then
                        task.wait(delayTime)
                    end
            end
            updProg(label .. #subset .. " placed", p1)
    end
    local function runStylePhase(subset, baseList, used, p0, p1)
                local regularStyled = {}
                local funcStyled = {}
                local paintQueue = {}
                local unmatched = {}
                local nameGroups = {}
                for _, blk in ipairs(baseList) do
                        if blk and blk.Parent and blk.Name then
                                nameGroups[blk.Name] = nameGroups[blk.Name] or {}
                                table.insert(nameGroups[blk.Name], blk)
                        end
                end
                local nameIdx = {}
                for i = 1, #subset do
                        if stopBuild then break end
                        local v = subset[i]
                        local b = nil
                        nameIdx[v.Name] = (nameIdx[v.Name] or 0) + 1
                        local group = nameGroups[v.Name]
                        if group then
                                for j = nameIdx[v.Name], #group do
                                        local candidate = group[j]
                                        if candidate and candidate.Parent and not used[candidate] and candidate:FindFirstChild("PPart") then
                                                b = candidate
                                                used[b] = true
                                                nameIdx[v.Name] = j
                                                break
                                        end
                                end
                        end
                        if not b then
                                b = findNearest(v.Name, v.skyWorldCF.Position, baseList, used)
                        end
                        if b and b:FindFirstChild("PPart") then
                                if v.ID ~= nil then
                                        placedById[v.ID] = b
                                        placedById[tostring(v.ID)] = b
                                end
                                if v.isRegular then
                                        if v.hasCo and v.Col then
                                                paintQueue[#paintQueue+1] = {b, v.Col}
                                        end
                                        if v.hasSz and v.Size then
                                                fastRescale(b, v.skyWorldCF, v.Size)
                                                regularStyled[#regularStyled+1] = {block=b, worldCF=v.worldCF, v=v}
                                        else
                                                pcall(function() b.PPart.CFrame = v.skyWorldCF end)
                                                regularStyled[#regularStyled+1] = {block=b, worldCF=v.worldCF, v=v}
                                        end
                                else
                                        funcStyled[#funcStyled+1] = {block=b, worldCF=v.worldCF, v=v}
                                end
                        else
                                unmatched[#unmatched+1] = v
                        end
                end
                if #unmatched > 0 then
                        updProg("Retrying " .. #unmatched .. " unmatched blocks...", p0 + 60)
                        task.wait(1.5)
                        local refreshedBase = folder:GetChildren()
                        local refreshedGroups = {}
                        for _, blk in ipairs(refreshedBase) do
                                if blk and blk.Parent and blk.Name and not used[blk] then
                                        refreshedGroups[blk.Name] = refreshedGroups[blk.Name] or {}
                                        table.insert(refreshedGroups[blk.Name], blk)
                                end
                        end
                        for _, v in ipairs(unmatched) do
                                if stopBuild then break end
                                local b = nil
                                local grp = refreshedGroups[v.Name]
                                if grp then
                                        for j = 1, #grp do
                                                local candidate = grp[j]
                                                if candidate and candidate.Parent and not used[candidate] and candidate:FindFirstChild("PPart") then
                                                        b = candidate
                                                        used[b] = true
                                                        break
                                                end
                                        end
                                end
                                if not b then
                                        b = findNearest(v.Name, v.skyWorldCF and v.skyWorldCF.Position or v.worldCF.Position, refreshedBase, used)
                                end
                                if b and b:FindFirstChild("PPart") then
                                        used[b] = true
                                        if v.ID ~= nil then
                                                placedById[v.ID] = b
                                                placedById[tostring(v.ID)] = b
                                        end
                                        if v.isRegular then
                                                if v.hasCo and v.Col then
                                                        paintQueue[#paintQueue+1] = {b, v.Col}
                                                end
                                                if v.hasSz and v.Size then
                                                        fastRescale(b, v.skyWorldCF, v.Size)
                                                        regularStyled[#regularStyled+1] = {block=b, worldCF=v.worldCF, v=v}
                                                else
                                                        pcall(function() b.PPart.CFrame = v.skyWorldCF end)
                                                        regularStyled[#regularStyled+1] = {block=b, worldCF=v.worldCF, v=v}
                                                end
                                        else
                                                funcStyled[#funcStyled+1] = {block=b, worldCF=v.worldCF, v=v}
                                        end
                                end
                        end
                end
                updProg("Painting " .. #paintQueue .. " blocks...", p0 + 70)
                if #paintQueue > 0 then
                        batchPaintSync(paintQueue)
                end
                local allStyled = {}
                for _, e in ipairs(regularStyled) do allStyled[#allStyled+1] = e end
                for _, e in ipairs(funcStyled) do allStyled[#allStyled+1] = e end
                return allStyled
        end
    local function applyBindTables(styledList, p0, p1)
        if not bindTool or not bindTool.Parent then
            bindTool = Character:FindFirstChild("BindTool") or LocalPlayer.Backpack:FindFirstChild("BindTool")
            if bindTool and bindTool.Parent ~= Character then bindTool.Parent = Character ; task.wait(0.05) end
            bindRF = bindTool and bindTool:FindFirstChild("RF")
        end
        if not bindRF then updProg("No BindTool RF, skipping binds", p0) return end
        local unbindRF = bindTool and bindTool:FindFirstChild("UnbindRF")
        local hasAnyBinds = false
        for _, e in ipairs(styledList) do
            if e.v and type(e.v.BindTable) == "table" then
                local bt = e.v.BindTable
                local cnt = 0
                for _ in pairs(bt) do cnt = cnt + 1 end
                if cnt > 0 then hasAnyBinds = true break end
            end
        end
        if not hasAnyBinds then return end
        do
            local unbound = {}
            for _, entry in ipairs(styledList) do
                if stopBuild then break end
                local bt = entry.v and entry.v.BindTable
                if type(bt) == "table" then
                    local sb = entry.block
                    if sb and unbindRF and not unbound[sb] then
                        unbound[sb] = true
                        invokeWithTimeout(unbindRF, {{sb}})
                    end
                end
            end
        end
        local done = 0
        local total = 0
        for _, entry in ipairs(styledList) do
            local bt = entry.v and entry.v.BindTable
            if type(bt) == "table" then
                for _ in pairs(bt) do total = total + 1 end
            end
        end
        for i, entry in ipairs(styledList) do
            if stopBuild then break end
            local bindTable = entry.v and entry.v.BindTable
            if type(bindTable) ~= "table" then continue end
            local seatBlock = entry.block
            if not seatBlock then continue end
            local isSwitchType = seatBlock.Name:find("Switch") ~= nil
                or seatBlock.Name:find("Delay") ~= nil
                or seatBlock.Name:find("Sensor") ~= nil
            local actionMap = {}
            for _, bindRow in pairs(bindTable) do
                if type(bindRow) ~= "table" then continue end
                local targetBlock = placedById[bindRow[1]] or placedById[tostring(bindRow[1])]
                local bindName = bindRow[2]
                local bindValue = tonumber(bindRow[3]) or bindRow[3]
                if not targetBlock or not bindName then continue end
                local bindObject = targetBlock:FindFirstChild(bindName) or targetBlock:FindFirstChild(bindName, true)
                if not bindObject then
                    pcall(function() bindObject = targetBlock:WaitForChild(bindName, 3) end)
                    if not bindObject then
                        pcall(function() bindObject = targetBlock:FindFirstChild(bindName, true) end)
                    end
                end
                if not bindObject then continue end
                local actionName
                if bindName == "BindUp" then
                    actionName = "Push"
                elseif bindName == "BindDown" then
                    actionName = "Pull"
                elseif bindName == "BindFire" or bindName == "BindActivate" then
                    actionName = "Activate"
                else
                    actionName = bindName:gsub("^Bind", "")
                end
                if not actionMap[actionName] then
                    actionMap[actionName] = {objs = {}, keys = {}}
                end
                table.insert(actionMap[actionName].objs, bindObject)
                table.insert(actionMap[actionName].keys, bindValue)
                done = done + 1
            end
            for actName, group in pairs(actionMap) do
                local firstArg = {[actName] = group.objs}
                local keyVal = #group.keys == 1 and group.keys[1] or group.keys
                local thirdArg = isSwitchType and {} or {[actName] = keyVal}
                if isSwitchType then
                    task.spawn(function()
                        pcall(function() bindRF:InvokeServer(firstArg, seatBlock, thirdArg, false) end)
                    end)
                else
                    invokeWithTimeout(bindRF, {firstArg, seatBlock, thirdArg, false})
                end
            end
            if i % 5 == 0 then task.wait() end
        end
        if done > 0 then updProg("Bound " .. done .. " controls", p1) end
    end
    local function applyPropertiesPhase(styledList, p0, p1, skipTransp)
        if not propertiesRF then updProg("No PropertiesTool RF, skipping props", p0) return end
        task.wait(0.05)
        local pbTotal = 0
        for _, entry in ipairs(styledList) do
            if not entry.block or not entry.v then continue end
            local v = entry.v
            local isSwitch = entry.block.Name == "Switch"
            if isSwitch or (v.NumberValues and next(v.NumberValues)) or (v.BoolValues and next(v.BoolValues)) or (v.SpringProps and next(v.SpringProps)) then
                pbTotal = pbTotal + 1
            end
        end
        local pbDone = 0
        local numValBatch = {}
        for _, entry in ipairs(styledList) do
            if stopBuild then break end
            if not entry.block or not entry.v then continue end
            local v = entry.v
            local b = entry.block
            if b.Name == "Switch" and shouldLegacySwitch(entry) then
                v.BoolValues = v.BoolValues or {}
                if v.BoolValues.Legacy == nil then
                    v.BoolValues.Legacy = true
                end
            end
            if not ((v.NumberValues and next(v.NumberValues)) or (v.BoolValues and next(v.BoolValues)) or (v.SpringProps and next(v.SpringProps))) then continue end
            applyBoolValues(b, v.BoolValues, propertiesRF)
            applyNumberValues(b, v.NumberValues, propertiesRF)
            if v.SpringProps and next(v.SpringProps) then
                local sp = v.SpringProps
                if sp.Stiffness then firePropertyRF(propertiesRF, "Stiffness", {b}, sp.Stiffness) end
                if sp.Damping then firePropertyRF(propertiesRF, "Damping", {b}, sp.Damping) end
                if sp.TargetLength then firePropertyRF(propertiesRF, "Target length", {b}, sp.TargetLength) end
                if sp.MaxLength then firePropertyRF(propertiesRF, "Max length", {b}, sp.MaxLength) end
                if sp.MinLength then firePropertyRF(propertiesRF, "Min length", {b}, sp.MinLength) end
                if sp.Length then firePropertyRF(propertiesRF, "Length", {b}, sp.Length) end
                if sp.AngleLimit then firePropertyRF(propertiesRF, "Angle limit", {b}, sp.AngleLimit) end
                if sp.MatchRotation then firePropertyRF(propertiesRF, "Match rotation", {b}) end
                if sp.ShowConstraint then firePropertyRF(propertiesRF, "Show constraint", {b}) end
            end
            pbDone = pbDone + 1
            if pbDone % 30 == 0 then task.wait() end
        end
        updProg("Properties done", p1)
    end
    local function runMovePhase(styledList, p0, p1)
            local moveOpRF = nil
            local trowelTool = Character:FindFirstChild("TrowelTool") or LocalPlayer.Backpack:FindFirstChild("TrowelTool")
            if trowelTool then
                    moveOpRF = trowelTool:FindFirstChild("OperationRF")
                    if trowelTool.Parent ~= Character then trowelTool.Parent = Character ; task.wait(0.05) end
            end
            for i, entry in ipairs(styledList) do
                    if stopBuild then break end
                    local b = entry.block
                    if b and b:FindFirstChild("PPart") then
                            local cf = entry.worldCF
                            local isBlock = b.Name:sub(-5) == "Block"
                            pcall(function() b.PPart.CFrame = cf end)
                            if isBlock and scaleRF then
                                    task.spawn(function()
                                            pcall(function() scaleRF:InvokeServer(b, b.PPart.Size, cf) end)
                                    end)
                            elseif not isBlock and moveOpRF then
                                    task.spawn(function()
                                            pcall(function() moveOpRF:InvokeServer({b}, cf, cf, "Move") end)
                                    end)
                            end
                    end
            end
            updProg("Moved " .. #styledList .. " blocks", p1)
    end
    local function deleteBlock(b)
        if not b or not b.Parent then return false end
        local ok = false
        if deleteRF then
            ok = pcall(function() deleteRF:InvokeServer(b) end) or ok
            ok = pcall(function() deleteRF:InvokeServer({b}) end) or ok
            ok = pcall(function() deleteRF:InvokeServer({{b}}) end) or ok
        end
        if not ok then
            pcall(function() b:Destroy() end)
        end
        return true
    end
    local function deletePlacedEntries(entries, p0, p1)
        local baseList = folder:GetChildren()
        local used = {}
        local deleted = 0
        for i, v in ipairs(entries) do
            if stopBuild then break end
            local b = findNearest(v.Name, v.skyWorldCF.Position, baseList, used)
            if b and deleteBlock(b) then
                deleted = deleted + 1
            end
            if i % PLACE_BATCH == 0 then
                task.wait()
                updProg("INF deleting saved blocks " .. i .. "/" .. #entries, p0 + math.floor(i / #entries * (p1 - p0)))
            end
        end
        task.wait(0.15)
        return deleted
    end
    equipAllTools()
    placeTool = Character:FindFirstChild("BuildingTool")
    scaleTool = Character:FindFirstChild("ScalingTool")
    paintTool = Character:FindFirstChild("PaintingTool")
    deleteTool = Character:FindFirstChild("DeleteTool") or Character:FindFirstChild("DeletingTool")
    propertiesTool = Character:FindFirstChild("PropertiesTool")
    bindTool = Character:FindFirstChild("BindTool")
    placeRF = placeTool and placeTool:FindFirstChild("RF")
    scaleRF = scaleTool and scaleTool:FindFirstChild("RF")
    paintRF = (paintTool and paintTool:FindFirstChild("RF"))
        or (LocalPlayer.Backpack:FindFirstChild("PaintingTool") and LocalPlayer.Backpack.PaintingTool:FindFirstChild("RF"))
    deleteRF = deleteTool and deleteTool:FindFirstChild("RF")
    propertiesRF = propertiesTool and propertiesTool:FindFirstChild("SetPropertieRF")
    bindRF = bindTool and bindTool:FindFirstChild("RF")
    local pistonFlat, restFlat = {}, {}
    for _, v in ipairs(flat) do
        if v.Name == "Piston" then
            pistonFlat[#pistonFlat + 1] = v
        else
            restFlat[#restFlat + 1] = v
        end
    end
    local allStyled, styledPistons = {}, {}
    if #pistonFlat > 0 and not stopBuild then
        updProg("Placing " .. #pistonFlat .. " pistons...", 0)
        runPlacePhase(pistonFlat, "Pistons ", 0, 15)
        if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
        updProg("Waiting for pistons...", 16)
        waitForN(math.floor(#pistonFlat * 0.95), math.max(5, #pistonFlat * 0.08))
        styledPistons = runStylePhase(pistonFlat, folder:GetChildren(), {}, 18, 30)
        if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
        updProg("Moving " .. #styledPistons .. " pistons...", 30)
        runMovePhase(styledPistons, 30, 40)
        if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
        updProg("Piston properties (no transparency)...", 40)
        applyPropertiesPhase(styledPistons, 40, 50, true)
        local pistonsToActivate = {}
        for _, entry in ipairs(styledPistons) do
            local ld = entry.v and entry.v.NumberValues and entry.v.NumberValues.LastDirection
            if entry.block and entry.block:FindFirstChild("PPart") and ld == 1 then
                pistonsToActivate[#pistonsToActivate + 1] = {block = entry.block, worldCF = entry.worldCF}
            end
        end
        if #pistonsToActivate >= 2 and not stopBuild then
            updProg("Pre-positioning pistons (moving up 10k studs)...", 48)
            local trowelTool = Character:FindFirstChild("TrowelTool") or LocalPlayer.Backpack:FindFirstChild("TrowelTool")
            if trowelTool then
                if trowelTool.Parent ~= Character then trowelTool.Parent = Character ; task.wait(0.05) end
                local moveOpRF = trowelTool:FindFirstChild("OperationRF")
                if moveOpRF then
                    for _, pd in ipairs(pistonsToActivate) do
                        local b = pd.block
                        if b and b:FindFirstChild("PPart") then
                            local currentCF = b:GetPivot()
                            local highCF = currentCF * CFrame.new(0, 10000, 0)
                            pcall(function() b.PPart.CFrame = highCF end)
                            task.spawn(function()
                                pcall(function() moveOpRF:InvokeServer({b}, currentCF, highCF, "Move") end)
                            end)
                            task.wait(0.1)
                        end
                    end
                    task.wait(0.5)
                    local pistonSet = {}
                    for _, pd in ipairs(pistonsToActivate) do pistonSet[pd.block] = true end
                    local otherPositions = {}
                    for _, b in ipairs(folder:GetChildren()) do
                        if not pistonSet[b] and b:FindFirstChild("PPart") then
                            otherPositions[#otherPositions + 1] = b.PPart.Position
                        end
                    end
                    local baseX = pistonsToActivate[1].block:FindFirstChild("PPart") and pistonsToActivate[1].block.PPart.Position.X or 0
                    local baseZ = pistonsToActivate[1].block:FindFirstChild("PPart") and pistonsToActivate[1].block.PPart.Position.Z or 0
                    local highY = pistonsToActivate[1].block:FindFirstChild("PPart") and pistonsToActivate[1].block.PPart.Position.Y or 10000
                    for idx, pd in ipairs(pistonsToActivate) do
                        local b = pd.block
                        if b and b:FindFirstChild("PPart") then
                            local targetX = baseX + (idx - 1) * 5
                            local targetZ = baseZ
                            local targetY = highY
                            local needsAdjust = true
                            local adjustOffset = 0
                            while needsAdjust and adjustOffset < 50 do
                                needsAdjust = false
                                local testPos = Vector3.new(targetX + adjustOffset, targetY, targetZ)
                                for _, op in ipairs(otherPositions) do
                                    if (testPos - op).Magnitude < 5 then
                                        needsAdjust = true
                                        adjustOffset = adjustOffset + 5
                                        break
                                    end
                                end
                                for prevIdx = 1, idx - 1 do
                                    local prevB = pistonsToActivate[prevIdx].block
                                    if prevB and prevB:FindFirstChild("PPart") then
                                        if (testPos - prevB.PPart.Position).Magnitude < 5 then
                                            needsAdjust = true
                                            adjustOffset = adjustOffset + 5
                                            break
                                        end
                                    end
                                end
                            end
                            targetX = targetX + adjustOffset
                            local currentCF = b:GetPivot()
                            local worldCF = pd.worldCF
                            local spacedCF = CFrame.new(targetX, targetY, targetZ) * (worldCF - worldCF.Position)
                            pcall(function() b.PPart.CFrame = spacedCF end)
                            task.spawn(function()
                                pcall(function() moveOpRF:InvokeServer({b}, currentCF, spacedCF, "Move") end)
                            end)
                            task.wait(0.1)
                        end
                    end
                    task.wait(0.5)
                end
            end
        end
        if #pistonsToActivate > 0 and not stopBuild and placeRF and myZone then
            updProg("Activating " .. #pistonsToActivate .. " pistons via button...", 50)
            local inputLocalScript = ReplicatedStorage:FindFirstChild("InputLocalScript")
            local queueBlocksRF = inputLocalScript and inputLocalScript:FindFirstChild("QueueBlocksRequest")
            if queueBlocksRF then
                for _, pd in ipairs(pistonsToActivate) do
                    if stopBuild then break end
                    local pistonBlock = pd.block
                    if pistonBlock and pistonBlock.Parent and pistonBlock:FindFirstChild("PPart") then
                        local foundBtn = nil
                        local bt = pd.v and pd.v.BindTable
                        if type(bt) == "table" then
                            for _, bindRow in pairs(bt) do
                                if type(bindRow) == "table" then
                                    local targetBlock = placedById[bindRow[1]] or placedById[tostring(bindRow[1])]
                                    if targetBlock and (targetBlock.Name == "Button" or targetBlock.Name == "Switch" or targetBlock.Name == "Sensor" or targetBlock.Name == "Delay") then
                                        foundBtn = targetBlock
                                        break
                                    end
                                end
                            end
                        end
                        activatePistonViaQueue(pistonBlock, foundBtn)
                        task.wait(3)
                    end
                end
                updProg("Pistons activated via QueueBlocksRequest", 55)
            else
                local buttonBlockID = getBlockID("Button")
                local activationBindTool = Character:FindFirstChild("BindTool") or LocalPlayer.Backpack:FindFirstChild("BindTool")
                local activationBindRF = activationBindTool and activationBindTool:FindFirstChild("RF")
                local activationUnbindRF = activationBindTool and activationBindTool:FindFirstChild("UnbindRF")
                if buttonBlockID > 0 and activationBindRF then
                    local beforeSet = {}
                    for _, b in ipairs(folder:GetChildren()) do beforeSet[b] = true end
                    local hrp = Character:FindFirstChild("HumanoidRootPart") or myZone
                    pcall(function() placeRF:InvokeServer("Button", buttonBlockID, myZone, myZone.CFrame:ToObjectSpace(CFrame.new(hrp.Position + Vector3.new(0, 5, 0))), true) end)
                    task.wait(0.5)
                    local placedBtn
                    for _, b in ipairs(folder:GetChildren()) do
                        if not beforeSet[b] and b.Name == "Button" and b:FindFirstChild("PPart") then placedBtn = b ; break end
                    end
                    if placedBtn then
                        local pushParts, pullParts = {}, {}
                        for _, pd in ipairs(pistonsToActivate) do
                            local bUp = pd.block:FindFirstChild("BindUp") or pd.block:FindFirstChild("BindUp", true)
                            local bDn = pd.block:FindFirstChild("BindDown") or pd.block:FindFirstChild("BindDown", true)
                            if bUp then pullParts[#pullParts + 1] = bUp end
                            if bDn then pushParts[#pushParts + 1] = bDn end
                        end
                        local bindFirstArg = {}
                        if #pushParts > 0 then bindFirstArg.Push = pushParts end
                        if #pullParts > 0 then bindFirstArg.Pull = pullParts end
                        if next(bindFirstArg) then
                            invokeWithTimeout(activationBindRF, {bindFirstArg, placedBtn, {}, false})
                            task.wait(0.3)
                            for _, pd in ipairs(pistonsToActivate) do
                                if stopBuild then break end
                                activatePistonViaQueue(pd.block, placedBtn)
                                task.wait(3)
                            end
                        end
                        pcall(function() deleteBlock(placedBtn) end)
                        updProg("Pistons activated", 55)
                    else
                        updProg("Piston activation: button not found", 55)
                    end
                end
            end
        end
        for _, entry in ipairs(styledPistons) do allStyled[#allStyled + 1] = entry end
        task.wait(0.2)
    end
    local restP0 = #pistonFlat > 0 and 60 or 0
    if #restFlat > 0 and not stopBuild then
        updProg("Placing " .. #restFlat .. " blocks...", restP0)
        runPlacePhase(restFlat, "Placing ", restP0, restP0 + 20)
        if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
        updProg("Waiting for blocks...", restP0 + 21)
        waitForN(math.floor((#pistonFlat + #restFlat) * 0.95), math.max(10, (#pistonFlat + #restFlat) * 0.04))
        local rUsed = {}
        for _, entry in ipairs(allStyled) do if entry.block then rUsed[entry.block] = true end end
        local styledRest = runStylePhase(restFlat, folder:GetChildren(), rUsed, restP0 + 23, restP0 + 50)
        if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
        updProg("Moving " .. #styledRest .. " blocks...", restP0 + 50)
        runMovePhase(styledRest, restP0 + 50, restP0 + 55)
        if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
        applyPropertiesPhase(styledRest, restP0 + 55, restP0 + 60)
        for _, entry in ipairs(styledRest) do allStyled[#allStyled + 1] = entry end
    end
    local legacyCount = applyLegacySwitches(allStyled, propertiesRF)
    if legacyCount > 0 then
        updProg("Legacy switches: " .. legacyCount, 94)
        task.wait(0.25)
    end
    applyBindTables(allStyled, 95, 99)
    if stopBuild then isBuilding = false ; setStatus("Stopped") ; return false end
    if #styledPistons > 0 and not stopBuild then
        updProg("Activating pistons via QueueBlocksRequest...", 99)
        for _, entry in ipairs(styledPistons) do
            if entry.block and entry.block.Parent and entry.block.Name == "Piston" and entry.block:FindFirstChild("PPart") then
                local ld = entry.v and entry.v.NumberValues and entry.v.NumberValues.LastDirection
                if ld == 1 then
                    local foundBtn = nil
                    local bt = entry.v and entry.v.BindTable
                    if type(bt) == "table" then
                        for _, bindRow in pairs(bt) do
                            if type(bindRow) == "table" then
                                local targetBlock = placedById[bindRow[1]] or placedById[tostring(bindRow[1])]
                                if targetBlock and (targetBlock.Name == "Button" or targetBlock.Name == "Switch" or targetBlock.Name == "Sensor" or targetBlock.Name == "Delay") then
                                    foundBtn = targetBlock
                                    break
                                end
                            end
                        end
                    end
                    if not foundBtn then
                        for _, otherEntry in ipairs(allStyled) do
                            if otherEntry.block and otherEntry.block.Name == "Button" and otherEntry.v and type(otherEntry.v.BindTable) == "table" then
                                local obBt = otherEntry.v.BindTable
                                for _, bindRow in pairs(obBt) do
                                    if type(bindRow) == "table" and (bindRow[1] == entry.v.ID or bindRow[1] == tostring(entry.v.ID)) then
                                        foundBtn = otherEntry.block
                                        break
                                    end
                                end
                                if foundBtn then break end
                            end
                        end
                    end
                    local ok, err = activatePistonViaQueue(entry.block, foundBtn)
                    if not ok then
                        pcall(function()
                            activatePistonViaQueue(entry.block, foundBtn)
                        end)
                    end
                    task.wait(3)
                end
            end
        end
    end
    if not stopBuild and #allStyled > 0 then
        updProg("Waiting for blocks to settle...", 97)
        local totalCount = #allStyled
        local maxWait = 12
        local startT = tick()
        local function countSettled()
            local settledCount = 0
            for _, entry in ipairs(allStyled) do
                local b = entry.block
                if b and b.Parent and b:FindFirstChild("PPart") then
                    local pp = b.PPart
                    local target = entry.worldCF
                    if target and (pp.Position - target.Position).Magnitude < 1.5 then
                        settledCount = settledCount + 1
                    end
                else
                    settledCount = settledCount + 1
                end
            end
            return settledCount
        end
        while countSettled() < totalCount * 0.9 and tick() - startT < maxWait do
            if stopBuild then break end
            task.wait(0.2)
        end
        updProg("Weld fix: ensuring collision ON on everything...", 97)
        if propertiesRF then
            local needCCOn = {}
            for _, entry in ipairs(allStyled) do
                if entry.block and entry.block.Parent and entry.block:FindFirstChild("PPart") and not isSpecialPropBlock(entry.block.Name) then
                    if not entry.block.PPart.CanCollide then
                        needCCOn[#needCCOn+1] = entry.block
                    end
                end
            end
            if #needCCOn > 0 then
                for i = 1, #needCCOn, 50 do
                    local chunk = {}
                    for j = i, math.min(i + 49, #needCCOn) do
                        chunk[#chunk+1] = needCCOn[j]
                    end
                    pcall(function() propertiesRF:InvokeServer("Collision", chunk) end)
                end
                task.wait(0.2)
            end
        end
        for _, entry in ipairs(allStyled) do
            if entry.v and entry.v.IsTwoPart and entry.block and entry.block.Parent and entry.block:FindFirstChild("PPart") and not isSpecialPropBlock(entry.block.Name) then
                pcall(function()
                    entry.block.PPart.CanCollide = true
                    for _, desc in ipairs(entry.block:GetDescendants()) do
                        if desc:IsA("BasePart") then
                            desc.CanCollide = true
                        end
                    end
                end)
            end
        end
        updProg("Weld fix (non-Block, batch Rotate)...", 98)
        local nonBlockList = {}
        local trowelTool = Character:FindFirstChild("TrowelTool") or LocalPlayer.Backpack:FindFirstChild("TrowelTool")
        if trowelTool and trowelTool.Parent ~= Character then trowelTool.Parent = Character ; task.wait(0.05) end
        local weldOpRF = trowelTool and trowelTool:FindFirstChild("OperationRF")
        for _, entry in ipairs(allStyled) do
            if stopBuild then break end
            if entry.block and entry.block.Parent and entry.block:FindFirstChild("PPart") then
                local isBlock = entry.block.Name:sub(-5) == "Block"
                if not isBlock then
                    nonBlockList[#nonBlockList+1] = entry
                end
            end
        end
        if #nonBlockList > 0 and weldOpRF then
            local identityCF = CFrame.new(0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1)
            local BATCH = 15
            local moveNonBlockList = {}
            local rotateConstraintList = {}
            local otherNonBlockList = {}
            for _, entry in ipairs(nonBlockList) do
                if entry.block and isMoveWeldBlock(entry.block.Name) then
                    moveNonBlockList[#moveNonBlockList + 1] = entry
                elseif entry.block and isRotateConstraintBlock(entry.block.Name) then
                    rotateConstraintList[#rotateConstraintList + 1] = entry
                else
                    otherNonBlockList[#otherNonBlockList + 1] = entry
                end
            end
            if #otherNonBlockList > 0 then
                for pass = 1, 3 do
                    if stopBuild then break end
                    updProg("Weld fix Rotate pass " .. pass .. "/3 (" .. #otherNonBlockList .. " parts)", 98)
                    local rotated = 0
                    for i = 1, #otherNonBlockList, BATCH do
                        if stopBuild then break end
                        local batch = {}
                        for j = i, math.min(i + BATCH - 1, #otherNonBlockList) do
                            local e = otherNonBlockList[j]
                            if e.block and e.block.Parent and e.block:FindFirstChild("PPart") then
                                batch[#batch+1] = e.block
                            end
                        end
                        if #batch > 0 then
                            pcall(function() weldOpRF:InvokeServer(batch, identityCF, identityCF, "Rotate") end)
                            rotated = rotated + #batch
                            task.wait(0.08)
                        end
                    end
                    task.wait(0.25)
                    if rotated == 0 then break end
                end
            end
            if #rotateConstraintList > 0 then
                updProg("Weld fix Bar/Rope/Spring (" .. #rotateConstraintList .. " parts)...", 98)
                for i = 1, #rotateConstraintList, BATCH do
                    if stopBuild then break end
                    local batch = {}
                    local batchCFs = {}
                    for j = i, math.min(i + BATCH - 1, #rotateConstraintList) do
                        local e = rotateConstraintList[j]
                        if e.block and e.block.Parent and e.block:FindFirstChild("PPart") and e.worldCF then
                            batch[#batch+1] = e.block
                            batchCFs[#batchCFs+1] = e.worldCF
                        end
                    end
                    if #batch > 0 then
                        for k, b in ipairs(batch) do
                            pcall(function()
                                local cf = batchCFs[k]
                                local rotCF = cf - cf.Position
                                b.PPart.CFrame = cf * CFrame.Angles(0, 0.01, 0)
                                weldOpRF:InvokeServer({b}, rotCF, rotCF * CFrame.Angles(0, 0.01, 0), "Rotate")
                            end)
                            task.wait(0.08)
                        end
                        task.wait(0.1)
                        for k, b in ipairs(batch) do
                            pcall(function()
                                local cf = batchCFs[k]
                                local rotCF = cf - cf.Position
                                b.PPart.CFrame = cf
                                weldOpRF:InvokeServer({b}, rotCF * CFrame.Angles(0, 0.01, 0), rotCF, "Rotate")
                            end)
                            task.wait(0.08)
                        end
                        task.wait(0.1)
                    end
                end
            end
            if #moveNonBlockList > 0 then
                updProg("Weld fix constraint blocks (" .. #moveNonBlockList .. " parts)...", 98)
                for i = 1, #moveNonBlockList, BATCH do
                    if stopBuild then break end
                    local batch = {}
                    local batchCFs = {}
                    for j = i, math.min(i + BATCH - 1, #moveNonBlockList) do
                        local e = moveNonBlockList[j]
                        if e.block and e.block.Parent and e.block:FindFirstChild("PPart") and e.worldCF then
                            batch[#batch+1] = e.block
                            batchCFs[#batchCFs+1] = e.worldCF
                        end
                    end
                    if #batch > 0 then
                        for k, b in ipairs(batch) do
                            pcall(function()
                                local cf = batchCFs[k]
                                b.PPart.CFrame = cf * CFrame.new(0, 0.1, 0)
                                weldOpRF:InvokeServer({b}, cf, cf * CFrame.new(0, 0.1, 0), "Move")
                            end)
                            task.wait(0.08)
                        end
                        task.wait(0.1)
                        for k, b in ipairs(batch) do
                            pcall(function()
                                local cf = batchCFs[k]
                                b.PPart.CFrame = cf
                                weldOpRF:InvokeServer({b}, cf * CFrame.new(0, 0.1, 0), cf, "Move")
                            end)
                            task.wait(0.08)
                        end
                        task.wait(0.1)
                    end
                end
            end
            updProg("Weld fix: restoring positions...", 98)
            for i = 1, #nonBlockList, BATCH do
                if stopBuild then break end
                local batch = {}
                local batchCFs = {}
                for j = i, math.min(i + BATCH - 1, #nonBlockList) do
                    local e = nonBlockList[j]
                    if e.block and e.block.Parent and e.block:FindFirstChild("PPart") and e.worldCF
                        and not isRotateConstraintBlock(e.block.Name) then
                        batch[#batch+1] = e.block
                        batchCFs[#batchCFs+1] = e.worldCF
                    end
                end
                if #batch > 0 then
                    for k, b in ipairs(batch) do
                        pcall(function()
                            local targetCF = batchCFs[k]
                            local currentCF = b:GetPivot()
                            b.PPart.CFrame = targetCF
                            weldOpRF:InvokeServer({b}, currentCF, targetCF, "Move")
                        end)
                        task.wait(0.05)
                    end
                    task.wait(0.05)
                end
            end
            task.wait(0.3)
        end
        if #nonBlockList > 0 and not stopBuild then
            local propTool = Character:FindFirstChild("PropertiesTool") or LocalPlayer.Backpack:FindFirstChild("PropertiesTool")
            if propTool and propTool.Parent ~= Character then propTool.Parent = Character ; task.wait(0.05) end
            propertiesRF = propTool and propTool:FindFirstChild("SetPropertieRF") or propertiesRF
            if propertiesRF then
                local ccToggleOn = {}
                for _, entry in ipairs(nonBlockList) do
                    local b = entry.block
                    local pp = b.PPart
                    local isConstraint = isSpecialPropBlock(b.Name)
                    if not isConstraint and not pp.CanCollide then
                        ccToggleOn[#ccToggleOn+1] = b
                    end
                end
                if #ccToggleOn > 0 then
                    pcall(function() propertiesRF:InvokeServer("Collision", ccToggleOn) end)
                    task.wait(0.1)
                end
                local twoPartCCToggle = {}
                for _, entry in ipairs(nonBlockList) do
                    if entry.v and entry.v.IsTwoPart and entry.block and entry.block.Parent and not isSpecialPropBlock(entry.block.Name) then
                        pcall(function()
                            entry.block.PPart.CanCollide = true
                            for _, desc in ipairs(entry.block:GetDescendants()) do
                                if desc:IsA("BasePart") then
                                    desc.CanCollide = true
                                end
                            end
                        end)
                        if not entry.block.PPart.CanCollide then
                            twoPartCCToggle[#twoPartCCToggle+1] = entry.block
                        end
                    end
                end
                if #twoPartCCToggle > 0 then
                    pcall(function() propertiesRF:InvokeServer("Collision", twoPartCCToggle) end)
                end
                task.wait(0.15)
                local nbTransp = 0
                for _, entry in ipairs(nonBlockList) do
                    if stopBuild then break end
                    local v = entry.v
                    if v and v.Transparency ~= nil and not isSpecialPropBlock(entry.block.Name) then
                        local t = tonumber(v.Transparency)
                        if t then
                            t = math.clamp(t, 0, 1)
                            pcall(function()
                                propertiesRF:InvokeServer("Transparency", {entry.block}, tostring(math.floor(t * 100 + 0.5)))
                            end)
                            pcall(function()
                                for _, desc in ipairs(entry.block:GetDescendants()) do
                                    if desc:IsA("BasePart") and desc.Name ~= "PPart" then
                                        desc.Transparency = t
                                    end
                                end
                            end)
                            nbTransp = nbTransp + 1
                        end
                    end
                    if nbTransp % 10 == 0 then task.wait(0.05) end
                end
                if nbTransp > 0 then task.wait(0.1) end
            end
            updProg("Weld fix done (" .. #nonBlockList .. " non-Block rotated)", 99)
        else
            updProg("Weld fix done", 99)
        end
    end
    if not stopBuild and propertiesRF then
        updProg("Applying all properties post-weld-fix...", 99)
        local postAnchorOn, postAnchorOff = {}, {}
        local postCcOn, postCcOff = {}, {}
        for _, entry in ipairs(allStyled) do
            if not entry.block or not entry.block.Parent or not entry.v or not entry.block:FindFirstChild("PPart") then continue end
            local v = entry.v
            local b = entry.block
            local pp = b.PPart
            local isBlock = b.Name:sub(-5) == "Block"
            local wantAnchor
            if v.Anchored ~= nil then
                wantAnchor = v.Anchored == true
            elseif not isBlock then
                wantAnchor = true
            end
            if wantAnchor ~= nil and pp.Anchored ~= wantAnchor then
                if wantAnchor then postAnchorOn[#postAnchorOn+1] = b else postAnchorOff[#postAnchorOff+1] = b end
            end
            if not isSpecialPropBlock(b.Name) then
                if v.CanCollide == false and pp.CanCollide then
                    postCcOff[#postCcOff+1] = b
                elseif v.CanCollide ~= false and not pp.CanCollide then
                    postCcOn[#postCcOn+1] = b
                end
            end
        end
        if #postAnchorOn > 0 then pcall(function() propertiesRF:InvokeServer("Anchored", postAnchorOn) end) end
        task.wait(0.05)
        if #postAnchorOff > 0 then pcall(function() propertiesRF:InvokeServer("Anchored", postAnchorOff) end) end
        task.wait(0.05)
        if #postCcOn > 0 then pcall(function() propertiesRF:InvokeServer("Collision", postCcOn) end) end
        task.wait(0.05)
        local postTranspGroups = {}
        local postShadowGroups = {}
        for _, entry in ipairs(allStyled) do
            if not entry.block or not entry.block.Parent or not entry.v or not entry.block:FindFirstChild("PPart") then continue end
            local v = entry.v
            local b = entry.block
            if v.Transparency ~= nil and not isSpecialPropBlock(b.Name) then
                local t = tonumber(v.Transparency)
                if t then
                    t = math.clamp(t, 0, 1)
                    local tStr = tostring(math.floor(t * 100 + 0.5))
                    postTranspGroups[tStr] = postTranspGroups[tStr] or {}
                    table.insert(postTranspGroups[tStr], b)
                end
            end
            if v.ShowShadow ~= nil then
                local val = v.ShowShadow == true
                local key = val and "1" or "0"
                postShadowGroups[key] = postShadowGroups[key] or {}
                table.insert(postShadowGroups[key], b)
            end
        end
        for valKey, blocks in pairs(postTranspGroups) do
            if #blocks > 0 then pcall(function() propertiesRF:InvokeServer("Transparency", blocks, valKey) end) end
            task.wait(0.05)
        end
        for valKey, blocks in pairs(postShadowGroups) do
            if #blocks > 0 then pcall(function() propertiesRF:InvokeServer("Cast shadow", blocks, valKey) end) end
            task.wait(0.05)
        end
        if #postCcOff > 0 then
            for i = 1, #postCcOff, 50 do
                local chunk = {}
                for j = i, math.min(i + 49, #postCcOff) do chunk[#chunk+1] = postCcOff[j] end
                pcall(function() propertiesRF:InvokeServer("Collision", chunk) end)
            end
            task.wait(0.1)
        end
        updProg("Properties applied", 99)
    end
    if #styledPistons > 0 and propertiesRF and not stopBuild then
        updProg("Piston transparency...", 99)
        local pDone = 0
        for _, entry in ipairs(styledPistons) do
            if stopBuild then break end
            if entry.block and entry.v and entry.v.Transparency ~= nil and entry.block.Name == "Piston" and entry.block:FindFirstChild("PPart") then
                local transparency = tonumber(entry.v.Transparency)
                if transparency then
                    transparency = math.clamp(transparency, 0, 1)
                    pcall(function()
                        firePropertyRF(propertiesRF, "Transparency", {entry.block}, tostring(math.floor(transparency * 100 + 0.5)))
                    end)
                    pDone = pDone + 1
                end
            end
            if pDone > 0 and pDone % 30 == 0 then task.wait() end
        end
        if pDone > 0 then
            task.wait(0.3)
            updProg("Piston transparency done (" .. pDone .. ")", 99)
        end
    end
    if not stopBuild and propertiesRF then
        local hingeTranspDone = 0
        for _, entry in ipairs(allStyled) do
            if stopBuild then break end
            if entry.block and entry.v and entry.v.Transparency ~= nil and entry.block.Name == "Hinge" and entry.block:FindFirstChild("PPart") then
                local transparency = tonumber(entry.v.Transparency)
                if transparency then
                    transparency = math.clamp(transparency, 0, 1)
                    pcall(function()
                        firePropertyRF(propertiesRF, "Transparency", {entry.block}, tostring(math.floor(transparency * 100 + 0.5)))
                    end)
                    hingeTranspDone = hingeTranspDone + 1
                end
            end
            if hingeTranspDone > 0 and hingeTranspDone % 30 == 0 then task.wait() end
        end
        if hingeTranspDone > 0 then
            task.wait(0.3)
            updProg("Hinge transparency done (" .. hingeTranspDone .. ")", 99)
        end
    end
    if not stopBuild and propertiesRF then
        local brsTranspDone = 0
        for _, entry in ipairs(allStyled) do
            if stopBuild then break end
            if entry.block and entry.v and entry.v.Transparency ~= nil and isRotateConstraintBlock(entry.block.Name) and entry.block:FindFirstChild("PPart") then
                local transparency = tonumber(entry.v.Transparency)
                if transparency then
                    transparency = math.clamp(transparency, 0, 1)
                    pcall(function()
                        firePropertyRF(propertiesRF, "Transparency", {entry.block}, tostring(math.floor(transparency * 100 + 0.5)))
                    end)
                    brsTranspDone = brsTranspDone + 1
                end
            end
            if brsTranspDone > 0 and brsTranspDone % 30 == 0 then task.wait() end
        end
        if brsTranspDone > 0 then
            task.wait(0.3)
            updProg("Bar/Rope/Spring transparency done (" .. brsTranspDone .. ")", 99)
        end
    end
    if not stopBuild and propertiesRF then
        local ccOffConstraint = {}
        for _, entry in ipairs(allStyled) do
            if entry.block and entry.block.Parent and entry.block:FindFirstChild("PPart") then
                local b = entry.block
                local v = entry.v
                if isSpecialPropBlock(b.Name) and v and v.CanCollide == false then
                    if b.PPart.CanCollide then
                        ccOffConstraint[#ccOffConstraint+1] = b
                    end
                end
            end
        end
        if #ccOffConstraint > 0 then
            updProg("Disabling collision on " .. #ccOffConstraint .. " constraint blocks...", 99)
            for i = 1, #ccOffConstraint, 50 do
                local chunk = {}
                for j = i, math.min(i + 49, #ccOffConstraint) do
                    chunk[#chunk+1] = ccOffConstraint[j]
                end
                pcall(function() propertiesRF:InvokeServer("Collision", chunk) end)
            end
            task.wait(0.1)
        end
    end
    updProg(stopBuild and "Stopped" or "Done! " .. total .. " blocks", 100)
    isBuilding = false
    pcall(function()
        local settingsFolder = LocalPlayer:FindFirstChild("Settings")
        if settingsFolder then
            local sbVal = settingsFolder:FindFirstChild("ShareBlocks")
            if sbVal then
                sbVal.Value = shareBlocksOriginal
            end
        end
    end)
    return true, placedById
end
local api = {}
function api.stop() stopBuild = true end
function api.build(buildData, zone, callback)
	if isBuilding then error("Already building!", 0) end
	local offsetY = Settings.buildOffsetY
	if zone then Settings.buildOffsetY = 0 end
	local data = convertAsuToPRS(buildData)
	local ok, result = pcall(pasteBuild, data, callback, zone)
	isBuilding, stopBuild, Settings.buildOffsetY = false, false, offsetY
	pcall(function() LocalPlayer.Settings.ShareBlocks.Value = shareBlocksOriginal end)
	if not ok then error(result, 0) end
	return result
end
function api.loadFile(path, callback)
	if isBuilding then return "Already building!" end
	local name = path:gsub("%.[Bb][Uu][Ii][Ll][Dd]$", "")
	local data, format = loadBuildFromFile(name, path)
	if not data then return "Cannot read file" end
	if format == "Asu" then data = convertAsuToPRS(data) end
	if not data or not next(data) then return "Build empty" end
	local ok, result = pcall(pasteBuild, data, callback)
	local stopped = stopBuild
	isBuilding, stopBuild = false, false
	pcall(function() LocalPlayer.Settings.ShareBlocks.Value = shareBlocksOriginal end)
	if not ok then return "Build error: " .. tostring(result) end
	if stopped then return "Stopped" end
	return result and "Done!" or "Nothing built (zone or blocks missing)"
end
return api
end
do
	local loading = false
	Look.getLoader = function()
		while loading do task.wait() end
		if not Look.loader then
			loading = true
			local ok, result = pcall(initBuildLoader, { Text = "" }, nil)
			loading = false
			if not ok then error(result, 0) end
			Look.loader = result
		end
		return Look.loader
	end

	local holder = new("Frame", { Position = UDim2.fromOffset(8, 54), Size = UDim2.new(1, -16, 1, -62),
		BackgroundTransparency = 1, ClipsDescendants = true, Visible = false, ZIndex = 400 }, Main)
	local page = frame(holder, UDim2.fromScale(1, 0), UDim2.fromScale(1, 1), Neon.bg)
	page.Active = true
	label(page, "BUILD FILES", UDim2.fromOffset(10, 8), UDim2.fromOffset(200, 18), 11)
	local list = scroller(page, UDim2.fromOffset(8, 32), UDim2.new(0.6, -12, 1, -40))
	local side = frame(page, UDim2.new(0.6, 4, 0, 32), UDim2.new(0.4, -12, 0, 250))
	local chosen = label(side, "No file selected", UDim2.fromOffset(10, 8), UDim2.new(1, -20, 0, 34), 11)
	local info = label(side, "Select a .build file", UDim2.fromOffset(10, 46), UDim2.new(1, -20, 0, 52), 9, Neon.green)
	chosen.TextWrapped, info.TextWrapped = true, true
	local track = frame(side, UDim2.fromOffset(10, 106), UDim2.new(1, -20, 0, 6), Neon.track)
	local fill = frame(track, UDim2.fromScale(0, 0), UDim2.fromScale(0, 1), Neon.purple)
	local function setFill(x)
		TweenService:Create(fill, TweenInfo.new(0.3, Enum.EasingStyle.Quint), { Size = UDim2.fromScale(math.clamp(x, 0, 1), 1) }):Play()
	end

	local selectedPath, rows = nil, {}
	local function refreshFiles()
		for _, row in ipairs(rows) do row:Destroy() end
		rows, selectedPath, chosen.Text = {}, nil, "No file selected"
		if not listfiles or not isfile or not readfile then info.Text = "File functions unavailable!" return end
		local found, seen = {}, {}
		local function scan(dir, depth)
			local ok, items = pcall(listfiles, dir)
			if not ok or type(items) ~= "table" then return end
			for _, path in ipairs(items) do
				if isfolder and isfolder(path) then
					if depth < 3 then scan(path, depth + 1) end
				elseif path:lower():match("%.build$") then
					local key = path:gsub("\\", "/"):gsub("^%./", "")
					if not seen[key] then seen[key] = true table.insert(found, path) end
				end
			end
		end
		scan("", 0)
		table.sort(found)
		for i, path in ipairs(found) do
			local name = path:match("[^/\\]+$")
			local row
			row = button(list, name, UDim2.fromOffset(0, 0), UDim2.new(1, -6, 0, 24), Neon.panel2, function()
				selectedPath, chosen.Text = path, name
				for _, other in ipairs(rows) do
					TweenService:Create(other, TweenInfo.new(0.25, Enum.EasingStyle.Quint),
						{ BackgroundColor3 = other == row and Neon.purple or Neon.panel2 }):Play()
				end
			end)
			row.LayoutOrder = i
			table.insert(rows, row)
			local zoom = row:FindFirstChildOfClass("UIScale")
			if zoom and Neon.anim ~= false and i <= 20 then
				zoom.Scale = 0.85
				TweenService:Create(zoom, TweenInfo.new(0.35, Enum.EasingStyle.Back, Enum.EasingDirection.Out, 0, false, i * 0.025), { Scale = 1 }):Play()
			end
		end
		info.Text = #found == 0 and "No .build files found" or "Select a .build file"
	end

	local working = false
	button(side, "BUILD", UDim2.fromOffset(10, 126), UDim2.new(1, -20, 0, 34), Neon.ok, function()
		if working or activeJob then info.Text = "Already working..." return end
		if not selectedPath then info.Text = "Select a .build file" return end
		working = true
		setFill(0)
		info.Text = "Keep all tools until build finishes"
		local ok, result = pcall(function()
			return Look.getLoader().loadFile(selectedPath, function(message, percent)
				info.Text = message
				setFill((percent or 0) / 100)
			end)
		end)
		working = false
		info.Text = ok and result or ("Loader error: " .. tostring(result))
		if not ok then warn("[BALKON] " .. tostring(result)) end
	end)
	button(side, "STOP", UDim2.fromOffset(10, 168), UDim2.new(1, -20, 0, 26), Neon.danger, function()
		if Look.loader then Look.loader.stop() end
	end)
	button(side, "REFRESH", UDim2.fromOffset(10, 202), UDim2.new(1, -20, 0, 26), Neon.blue, refreshFiles)

	local tabs = frame(Header, UDim2.fromOffset(360, 7), UDim2.fromOffset(200, 26), Neon.dark)
	local marker = frame(tabs, UDim2.new(0, 2, 0, 2), UDim2.new(0.5, -4, 1, -4), Neon.purple)
	local current, turn = 1, 0
	local function show(index)
		if index == current then return end
		current = index
		turn += 1
		local mine = turn
		local time = Neon.anim == false and 0 or 0.4
		local ease = TweenInfo.new(time, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
		TweenService:Create(marker, ease, { Position = UDim2.new((index - 1) * 0.5, 2, 0, 2) }):Play()
		if index == 2 then
			FileMenu.Visible, MaterialMenu.Visible = false, false
			holder.Visible = true
			TweenService:Create(page, ease, { Position = UDim2.fromScale(0, 0) }):Play()
			refreshFiles()
		else
			TweenService:Create(page, ease, { Position = UDim2.fromScale(1, 0) }):Play()
			task.delay(time, function()
				if mine == turn then holder.Visible = false end
			end)
		end
	end
	for i, title in ipairs({ ".OBJ", ".BUILD" }) do
		local tab = button(tabs, title, UDim2.new((i - 1) * 0.5, 0, 0, 0), UDim2.new(0.5, 0, 1, 0), nil, function() show(i) end)
		tab.BackgroundTransparency, tab.ZIndex = 1, 3
	end
end
print("[BALKON] Loaded")
