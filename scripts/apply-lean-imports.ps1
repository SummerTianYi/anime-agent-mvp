# Set the import options that keep the avatar small in memory, then re-import.
# Assets are local-only, so their .import files are not in Git: run this once
# after installing them. Close the avatar first. -Godot: path to Godot 4.7.2.
[CmdletBinding()]
param(
    [string]$ProjectPath,
    [string]$Godot
)
$ErrorActionPreference = 'Stop'
# Windows PowerShell 5.1 leaves $PSScriptRoot empty in parameter defaults.
if (-not $ProjectPath) { $ProjectPath = Join-Path $PSScriptRoot '..\apps\avatar-runtime' }
if (-not $Godot) { $Godot = Join-Path $PSScriptRoot '..\..\tools\godot-4.7.2\Godot_v4.7.2-stable_win64_console.exe' }
$project = (Resolve-Path -LiteralPath $ProjectPath).Path
if (-not (Test-Path -LiteralPath $Godot)) { throw "Godot not found: $Godot" }

function Set-ImportOption([string]$Path, [string]$From, [string]$To) {
    $text = [IO.File]::ReadAllText($Path)
    if ($text.Contains($To)) { return }
    if (-not $text.Contains($From)) { throw "Unexpected import settings: $Path" }
    [IO.File]::WriteAllText($Path, $text.Replace($From, $To))
}

# Avatar atlases: BC7 instead of DXT1. Close to the PNG, a quarter of its size.
foreach ($file in Get-ChildItem -Path (Join-Path $project 'assets\luotianyi_v4_tex_*.png.import')) {
    Set-ImportOption $file.FullName 'compress/high_quality=false' 'compress/high_quality=true'
}
# Motion clips: skeleton and animation only.
foreach ($file in Get-ChildItem -Path (Join-Path $project 'assets\motions\luotianyi_*.glb.import')) {
    Set-ImportOption $file.FullName 'import_script/path=""' 'import_script/path="res://strip_motion_mesh.gd"'
}
& $Godot --headless --path $project --import
if ($LASTEXITCODE -ne 0) { throw "Godot import failed with exit code $LASTEXITCODE" }
$left = @(Get-ChildItem -Path (Join-Path $project 'assets\luotianyi_v4_tex_*.png.import') |
    Where-Object { -not [IO.File]::ReadAllText($_.FullName).Contains('.bptc.ctex') })
if ($left.Count) { throw "Not re-imported: $($left.Name -join ', ')" }
Write-Host 'LEAN_IMPORTS_OK'
