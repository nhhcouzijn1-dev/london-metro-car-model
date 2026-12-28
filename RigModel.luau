-- RigModel: plak in de Command Bar van Studio, met het geimporteerde model geselecteerd.
-- Leest de markers uit creature_kit.py, maakt scharnieren, neon, glas, stoelen en lampen,
-- en ruimt de markers daarna op. Doe dit VOOR je het model draait of verplaatst.
-- export() vult de drie regels hieronder al goed in.
local KIND = "vehicle" -- creature | npc | prop | building | kit | tool | vehicle
local GLOW = Color3.fromHex("FFF3DC")
local GLASS = Color3.fromHex("5C6B70")

local ROOT = {
	creature = "Body",
	npc = "LowerTorso",
	prop = "Body",
	building = "Body",
	tool = "Handle",
	vehicle = "Body",
}
-- vorm waar je tegenaan botst; soorten die hier niet staan houden de keuze van Studio
local COLLISION = {
	prop = Enum.CollisionFidelity.Hull,
	building = Enum.CollisionFidelity.PreciseConvexDecomposition, -- anders zit de deuropening dicht
	kit = Enum.CollisionFidelity.PreciseConvexDecomposition,
	tool = Enum.CollisionFidelity.Box,
}
-- standaardnamen van R15, zodat gewone Roblox-animaties werken
local R15 = {
	UpperTorso = "Waist",
	Head = "Neck",
	LeftUpperArm = "LeftShoulder",
	LeftLowerArm = "LeftElbow",
	LeftHand = "LeftWrist",
	RightUpperArm = "RightShoulder",
	RightLowerArm = "RightElbow",
	RightHand = "RightWrist",
	LeftUpperLeg = "LeftHip",
	LeftLowerLeg = "LeftKnee",
	LeftFoot = "LeftAnkle",
	RightUpperLeg = "RightHip",
	RightLowerLeg = "RightKnee",
	RightFoot = "RightAnkle",
}
local STATIC = KIND == "prop" or KIND == "building" or KIND == "kit"

local model = game:GetService("Selection"):Get()[1]
assert(model and model:IsA("Model"), "Selecteer eerst het geimporteerde model")

-- 1. Delen en markers uit elkaar halen
local parts: { [string]: MeshPart } = {}
local joints: { { part: string, parent: string, kind: string, mesh: MeshPart } } = {}
local points: { { name: string, part: string, mesh: MeshPart } } = {}
local marks: { [string]: MeshPart } = {}
for _, d in model:GetDescendants() do
	if d:IsA("MeshPart") then
		-- glTF kan namen een _Node-achtervoegsel geven
		local name = string.gsub(d.Name, "_Node$", "")
		local fields = string.split(name, "__")
		local joint = string.match(fields[1], "^Joint_(.+)$")
		local spot = string.match(fields[1], "^Attach_(.+)$")
		local mark = string.match(name, "^Mark_(.+)$")
		if mark then
			marks[mark] = d
		elseif joint and fields[2] then
			table.insert(joints, { part = joint, parent = fields[2], kind = fields[3] or "motor", mesh = d })
		elseif spot and fields[2] then
			table.insert(points, { name = spot, part = fields[2], mesh = d })
		else
			d.Name = name
			parts[name] = d
		end
	end
end

local function find(name: string): MeshPart?
	return parts[name] or parts[name .. "_Glow"] or parts[name .. "_Glass"]
end

local root = if KIND == "kit" then nil else parts[ROOT[KIND]]
assert(root or KIND == "kit", `Geen MeshPart '{ROOT[KIND]}' gevonden; controleer de namen in de Explorer`)

-- waar zit de voorkant? Zo maakt het niet uit hoe de Importer de assen heeft gezet
local facing = CFrame.identity
local origin = Vector3.zero
if marks.Front and marks.Origin then
	origin = marks.Origin.Position
	local d = marks.Front.Position - origin
	facing = CFrame.lookAt(Vector3.zero, Vector3.new(d.X, 0, d.Z))
end

-- assen zoals in animaties.json: x = zijkant, y = omhoog, z = voorkant
local modelAxes = CFrame.fromMatrix(Vector3.zero, -facing.RightVector, facing.UpVector, facing.LookVector)

-- 2. Hulpfuncties
local function weld(p0: BasePart, p1: BasePart)
	local w = Instance.new("WeldConstraint")
	w.Part0, w.Part1 = p0, p1
	w.Parent = p1
end

local function motor(p0: BasePart, p1: BasePart, at: CFrame, name: string, parent: Instance)
	local m = Instance.new("Motor6D")
	m.Name = name
	m.Part0, m.Part1 = p0, p1
	m.C0 = p0.CFrame:ToObjectSpace(at)
	m.C1 = p1.CFrame:ToObjectSpace(at)
	m:SetAttribute("As", at.Rotation:Inverse() * modelAxes)
	m.Parent = parent
end

-- een langgerekte marker wijst de draaias aan; een kubus houdt gewoon de assen van het model
local function jointFrame(mesh: MeshPart): CFrame
	local s = mesh.Size
	local long = math.max(s.X, s.Y, s.Z)
	if long < 2 * math.min(s.X, s.Y, s.Z) then
		return (if KIND == "npc" then facing else CFrame.identity) + mesh.Position
	end
	local cf = mesh.CFrame
	local axis = if long == s.X then cf.XVector elseif long == s.Y then cf.YVector else cf.ZVector
	if axis:Dot(facing.RightVector + facing.UpVector + facing.LookVector) < 0 then
		axis = -axis
	end
	local side = if math.abs(axis.Y) > 0.9 then facing.LookVector else Vector3.yAxis
	return CFrame.fromMatrix(mesh.Position, axis, (side - axis * side:Dot(axis)).Unit)
end

local function hinge(p0: BasePart, p1: BasePart, at: CFrame, name: string, kind: string)
	local a0, a1 = Instance.new("Attachment"), Instance.new("Attachment")
	a0.Name, a1.Name = name .. "_Vast", name .. "_Draait"
	a0.CFrame = p0.CFrame:ToObjectSpace(at)
	a1.CFrame = p1.CFrame:ToObjectSpace(at)
	a0.Parent, a1.Parent = p0, p1
	local h = Instance.new("HingeConstraint")
	h.Name = name
	h.Attachment0, h.Attachment1 = a0, a1
	if kind == "hinge" then -- deur of deksel: zet TargetAngle vanuit een script
		h.ActuatorType = Enum.ActuatorType.Servo
		h.ServoMaxTorque = 1e7
		h.AngularSpeed = 3
		h.TargetAngle = 0
	else -- spin draait meteen, wheel staat stil tot je rijscript AngularVelocity zet
		h.ActuatorType = Enum.ActuatorType.Motor
		h.MotorMaxTorque = 1e7
		h.AngularVelocity = if kind == "spin" then 1 else 0
	end
	h.Parent = p1
	local skip = Instance.new("NoCollisionConstraint")
	skip.Part0, skip.Part1 = p0, p1
	skip.Parent = p1
end

-- 3. Scharnieren
local moving: { [string]: boolean } = {}
local jointed: { [string]: boolean } = {}
local wheels: { [string]: boolean } = {}
for _, j in joints do
	local p0, p1 = find(j.parent), find(j.part)
	if p0 and p1 then
		jointed[j.part] = true
		moving[j.part] = j.kind ~= "weld"
		wheels[j.part] = j.kind == "wheel"
		if j.kind == "motor" then
			motor(p0, p1, jointFrame(j.mesh), if KIND == "npc" then R15[j.part] or j.part else j.part, if KIND == "npc" then p1 else p0)
		elseif j.kind == "weld" then
			weld(p0, p1)
		else
			hinge(p0, p1, jointFrame(j.mesh), j.part, j.kind)
		end
	else
		warn("Scharnier overgeslagen:", j.part, "->", j.parent)
	end
end
-- wat aan een bewegend deel vastzit, beweegt mee
for _ = 1, #joints do
	for _, j in joints do
		if moving[j.parent] then
			moving[j.part] = true
		end
	end
end

-- 4. Materiaal, botsen en vastzetten
for name, p in parts do
	local glow = string.match(name, "^(.+)_Glow$")
	local glass = string.match(name, "^(.+)_Glass$")
	local base = glow or glass or name
	if glow or glass then
		local skin = p:FindFirstChildOfClass("SurfaceAppearance")
		if skin then
			skin:Destroy()
		end
		p.TextureID = ""
		p.Color = if glow then GLOW else GLASS
		p.Material = if glow then Enum.Material.Neon else Enum.Material.Glass
		p.Transparency = if glow then 0 else 0.4
	end

	local host = parts[base]
	if host and host ~= p then
		weld(host, p)
	elseif root and p ~= root and not jointed[base] then
		weld(root, p) -- los deel zonder scharnier: anders valt het eraf
	end

	if KIND == "creature" then
		p.Anchored = p == root
		p.CanCollide = p == root
		p.Massless = p ~= root
	elseif STATIC then
		p.Anchored = not moving[base]
		p.CanCollide = not glow
	else
		p.Anchored = false
		p.CanCollide = (KIND == "vehicle" and (p == root or wheels[name] == true))
			or (KIND == "npc" and (name == "Head" or name == "UpperTorso" or name == "LowerTorso"))
		p.Massless = KIND ~= "npc" and p ~= root and not wheels[name]
	end

	local shape = if wheels[name] then Enum.CollisionFidelity.Hull else COLLISION[KIND]
	if shape then
		local ok = pcall(function()
			p.CollisionFidelity = shape
		end)
		if not ok then
			warn("Zet CollisionFidelity zelf op", shape.Name, "voor", name)
		end
	end
end

-- 5. Plekken: greep, stoelen, lampen, attachments
local grip: CFrame? = nil
for _, q in points do
	local host = find(q.part)
	local at = facing + q.mesh.Position
	if not host then
		warn("Punt overgeslagen:", q.name, "->", q.part)
	elseif q.name == "Grip" and KIND == "tool" then
		grip = at
	elseif string.match(q.name, "^Seat") then
		local seat = Instance.new(if KIND == "vehicle" and q.name == "Seat" then "VehicleSeat" else "Seat") :: BasePart
		seat.Name = q.name
		seat.Size = Vector3.new(2, 0.4, 2)
		seat.CFrame = at
		seat.Transparency = 1
		seat.CanCollide = false
		seat.Massless = true
		seat.Anchored = host.Anchored
		seat.Parent = model
		weld(host, seat)
	else
		local a = Instance.new("Attachment")
		a.Name = q.name
		a.CFrame = host.CFrame:ToObjectSpace(at)
		a.Parent = host
		if string.match(q.name, "^Light") then
			local light = Instance.new("PointLight")
			light.Color = GLOW
			light.Range = 16
			light.Parent = a
		end
	end
end

-- 6. Opruimen: markers weg, delen direct onder het model
for _, list in { joints, points } do
	for _, q in list do
		q.mesh:Destroy()
	end
end
for _, m in marks do
	m:Destroy()
end
for _, p in parts do
	p.Parent = model
end
for _, d in model:GetChildren() do
	if d:IsA("Model") and not d:FindFirstChildWhichIsA("BasePart", true) then
		d:Destroy()
	end
end

-- 7. Afwerking per soort
if KIND == "kit" then
	-- elk stuk wordt een eigen model met het draaipunt op de snaphoek
	for name, p in parts do
		if not string.match(name, "_Glow$") and not string.match(name, "_Glass$") then
			local piece = Instance.new("Model")
			piece.Name = name
			local pivot = facing + p:GetPivot().Position
			for _, q in { p, parts[name .. "_Glow"], parts[name .. "_Glass"] } do
				q.Parent = piece
			end
			piece.WorldPivot = pivot
			piece.Parent = model
		end
	end
elseif STATIC then
	model.WorldPivot = facing + origin
elseif KIND == "npc" then
	local box, size = model:GetBoundingBox()
	local floor = box.Position.Y - size.Y / 2
	local hrp = Instance.new("Part")
	hrp.Name = "HumanoidRootPart"
	hrp.Size = Vector3.new(2, 2, 1)
	hrp.CFrame = facing + root.Position
	hrp.Transparency = 1
	hrp.CanCollide = false
	hrp.Parent = model
	motor(hrp, root, hrp.CFrame, "Root", root)
	local humanoid = Instance.new("Humanoid")
	humanoid.RigType = Enum.HumanoidRigType.R15
	humanoid.HipHeight = hrp.Position.Y - hrp.Size.Y / 2 - floor
	Instance.new("Animator").Parent = humanoid
	humanoid.Parent = model
	model.PrimaryPart = hrp
else
	root.PivotOffset = if KIND == "creature" then root.PivotOffset else root.CFrame:ToObjectSpace(facing + origin)
	model.PrimaryPart = root
end
if KIND == "creature" then
	root:SetAttribute("As", root.CFrame:ToObjectSpace(modelAxes + origin))
	model:AddTag("Creature")
end
if not STATIC and KIND ~= "tool" then
	model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
end

local height = model:GetExtentsSize().Y
if KIND == "tool" then
	local tool = Instance.new("Tool")
	tool.Name = model.Name
	if grip then
		tool.Grip = root.CFrame:ToObjectSpace(grip)
	end
	for _, child in model:GetChildren() do
		child.Parent = tool
	end
	tool.Parent = game:GetService("StarterPack")
	model:Destroy()
	print("Tool staat in StarterPack. Klik op Play en pak hem met toets 1.")
end
print("Klaar:", KIND, "-", #joints, "scharnieren,", #points, "punten. Hoogte in studs:", height)
