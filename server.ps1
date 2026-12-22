param(
    [int]$Port = 8080
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
$PublicDir = Join-Path $Root "public"
$DbDir = Join-Path $Root "database"
$DbFile = Join-Path $DbDir "users.json"

if (-not (Test-Path $DbDir)) {
    New-Item -ItemType Directory -Path $DbDir | Out-Null
}
if (-not (Test-Path $DbFile)) {
    [System.IO.File]::WriteAllText($DbFile, "[]", [System.Text.UTF8Encoding]::new($false))
}

function Get-PasswordHash {
    param(
        [string]$Password,
        [string]$SaltBase64 = ""
    )
    if ([string]::IsNullOrEmpty($SaltBase64)) {
        $saltBytes = New-Object byte[] 16
        $rng = New-Object System.Security.Cryptography.RNGCryptoServiceProvider
        $rng.GetBytes($saltBytes)
        $rng.Dispose()
        $SaltBase64 = [Convert]::ToBase64String($saltBytes)
    }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $inputBytes = [System.Text.Encoding]::UTF8.GetBytes($SaltBase64 + ":" + $Password)
        $hashBytes = $sha.ComputeHash($inputBytes)
        $hashBase64 = [Convert]::ToBase64String($hashBytes)
    } finally {
        $sha.Dispose()
    }
    return @{
        Salt = $SaltBase64
        Hash = $hashBase64
        Stored = "sha256`$$SaltBase64`$$hashBase64"
    }
}

function Read-Users {
    $raw = [System.IO.File]::ReadAllText($DbFile, [System.Text.Encoding]::UTF8).Trim()
    if ([string]::IsNullOrEmpty($raw) -or $raw -eq "[]") {
        return @()
    }
    $parsed = $raw | ConvertFrom-Json
    if ($parsed -is [System.Array]) {
        return @($parsed)
    }
    return @($parsed)
}

function Save-Users {
    param([array]$Users)
    if ($Users.Count -eq 0) {
        $json = "[]"
    } elseif ($Users.Count -eq 1) {
        $json = "[" + ($Users[0] | ConvertTo-Json -Depth 5) + "]"
    } else {
        $json = $Users | ConvertTo-Json -Depth 5
    }
    [System.IO.File]::WriteAllText($DbFile, $json, [System.Text.UTF8Encoding]::new($false))
}

function Send-JsonResponse {
    param(
        $Response,
        [int]$StatusCode,
        $Data
    )
    $json = $Data | ConvertTo-Json -Depth 5
    $buffer = [System.Text.Encoding]::UTF8.GetBytes($json)
    $Response.StatusCode = $StatusCode
    $Response.ContentType = "application/json; charset=utf-8"
    $Response.ContentLength64 = $buffer.Length
    $Response.OutputStream.Write($buffer, 0, $buffer.Length)
    $Response.OutputStream.Close()
}

function Read-RequestBody {
    param($Request)
    $reader = New-Object System.IO.StreamReader($Request.InputStream, [System.Text.Encoding]::UTF8)
    try {
        return $reader.ReadToEnd()
    } finally {
        $reader.Dispose()
    }
}

$Prefix = "http://localhost:$Port/"
$Listener = New-Object System.Net.HttpListener
$Listener.Prefixes.Add($Prefix)
$Listener.Start()

Write-Host "========================================" -ForegroundColor Cyan
Write-Host " UIT Mini Backend dang chay!" -ForegroundColor Green
Write-Host " Mo trinh duyet: $Prefix" -ForegroundColor Yellow
Write-Host " Database file : $DbFile" -ForegroundColor Gray
Write-Host " Nhan Ctrl+C de dung server." -ForegroundColor Gray
Write-Host "========================================" -ForegroundColor Cyan

try {
    while ($Listener.IsListening) {
        $context = $Listener.GetContext()
        $request = $context.Request
        $response = $context.Response
        $path = $request.Url.AbsolutePath.ToLower()
        $method = $request.HttpMethod.ToUpper()

        try {
            if ($method -eq "GET" -and ($path -eq "/" -or $path -eq "/index.html")) {
                $htmlPath = Join-Path $PublicDir "index.html"
                $bytes = [System.IO.File]::ReadAllBytes($htmlPath)
                $response.StatusCode = 200
                $response.ContentType = "text/html; charset=utf-8"
                $response.ContentLength64 = $bytes.Length
                $response.OutputStream.Write($bytes, 0, $bytes.Length)
                $response.OutputStream.Close()
            }
            elseif ($method -eq "POST" -and $path -eq "/api/register") {
                $bodyText = Read-RequestBody -Request $request
                $body = $bodyText | ConvertFrom-Json
                $username = ([string]$body.username).Trim()
                $password = [string]$body.password

                if ($username.Length -lt 3) {
                    Send-JsonResponse -Response $response -StatusCode 400 -Data @{
                        ok = $false
                        message = "Tên tài khoản cần ít nhất 3 ký tự nha!"
                    }
                    continue
                }
                if ($password.Length -lt 4) {
                    Send-JsonResponse -Response $response -StatusCode 400 -Data @{
                        ok = $false
                        message = "Mật khẩu cần ít nhất 4 ký tự nha!"
                    }
                    continue
                }

                $users = @(Read-Users)
                $exists = $users | Where-Object { ([string]$_.username).ToLower() -eq $username.ToLower() }
                if ($exists) {
                    Send-JsonResponse -Response $response -StatusCode 409 -Data @{
                        ok = $false
                        message = "Tài khoản '$username' đã tồn tại rồi!"
                    }
                    continue
                }

                $hashed = Get-PasswordHash -Password $password
                $newUser = [PSCustomObject]@{
                    id = $users.Count + 1
                    username = $username
                    passwordHash = $hashed.Stored
                    createdAt = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
                }
                $users += $newUser
                Save-Users -Users $users

                Write-Host "[REGISTER] Da luu user '$username' vao database/users.json" -ForegroundColor Green
                Send-JsonResponse -Response $response -StatusCode 201 -Data @{
                    ok = $true
                    message = "Tạo tài khoản '$username' thành công! Giờ chuyển qua tab Đăng nhập nhé."
                    user = @{
                        id = $newUser.id
                        username = $newUser.username
                        passwordHash = $newUser.passwordHash
                        createdAt = $newUser.createdAt
                    }
                }
            }
            elseif ($method -eq "POST" -and $path -eq "/api/login") {
                $bodyText = Read-RequestBody -Request $request
                $body = $bodyText | ConvertFrom-Json
                $username = ([string]$body.username).Trim()
                $password = [string]$body.password

                $users = @(Read-Users)
                $user = $users | Where-Object { ([string]$_.username).ToLower() -eq $username.ToLower() } | Select-Object -First 1

                if (-not $user) {
                    Send-JsonResponse -Response $response -StatusCode 401 -Data @{
                        ok = $false
                        message = "Không tìm thấy tài khoản '$username' trong database!"
                    }
                    continue
                }

                $parts = ([string]$user.passwordHash) -split '\$'
                if ($parts.Length -ne 3) {
                    Send-JsonResponse -Response $response -StatusCode 500 -Data @{
                        ok = $false
                        message = "Dữ liệu mật khẩu trong database không hợp lệ."
                    }
                    continue
                }

                $salt = $parts[1]
                $check = Get-PasswordHash -Password $password -SaltBase64 $salt

                if ($check.Stored -ne $user.passwordHash) {
                    Write-Host "[LOGIN FAIL] Sai mat khau cho '$username'" -ForegroundColor Yellow
                    Send-JsonResponse -Response $response -StatusCode 401 -Data @{
                        ok = $false
                        message = "Sai mật khẩu rồi! Thử lại nhé."
                    }
                    continue
                }

                Write-Host "[LOGIN OK] User '$username' da dang nhap thanh cong!" -ForegroundColor Cyan
                Send-JsonResponse -Response $response -StatusCode 200 -Data @{
                    ok = $true
                    message = "chúc mừng sinh viên uit đã có kiến thức 1 ít về backend"
                    user = @{
                        id = $user.id
                        username = $user.username
                        passwordHash = $user.passwordHash
                        createdAt = $user.createdAt
                    }
                }
            }
            elseif ($method -eq "GET" -and $path -eq "/api/users") {
                $users = @(Read-Users)
                Send-JsonResponse -Response $response -StatusCode 200 -Data @{
                    ok = $true
                    dbPath = $DbFile
                    count = $users.Count
                    users = $users
                }
            }
            else {
                Send-JsonResponse -Response $response -StatusCode 404 -Data @{
                    ok = $false
                    message = "Không tìm thấy đường dẫn: $path"
                }
            }
        } catch {
            Write-Host "[ERROR] $($_.Exception.Message)" -ForegroundColor Red
            Send-JsonResponse -Response $response -StatusCode 500 -Data @{
                ok = $false
                message = "Lỗi server: $($_.Exception.Message)"
            }
        }
    }
} finally {
    $Listener.Stop()
    $Listener.Close()
}
