# Script para testar conectividade de rede - Versão com salvamento na área de trabalho

param( 
    [int]$TimeoutSeconds = 5,
    [int]$PingCount     = 1,
    [string[]]$AdditionalSites = @()
)

# Define os sites padrão que sempre serão testados
$defaultWebsites = @( 
    "google.com", 
    "microsoft.com", 
    "github.com", 
    "teams.microsoft.com" 
)

# Função que valida se a string passada é um domínio/URL aceitável
function Test-ValidDomain {
    param([string]$Domain)                          

    $Domain = $Domain -replace '^https?://', ''
    $Domain = ($Domain -split '/')[0]

    if ($Domain -match '^[a-zA-Z0-9]([a-zA-Z0-9\-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9\-]{0,61}[a-zA-Z0-9])?)*$') {
        return $Domain
    }
    return $null
}

# Função que faz interação para coletar sites adicionais do usuário
function Get-AdditionalSites {
    $userSites = @()

    Write-Host "`nSITES ADICIONAIS" -ForegroundColor Magenta
    Write-Host "Deseja adicionar sites personalizados para teste? (S/N): " -NoNewline -ForegroundColor Yellow
    $addSites = Read-Host

    if ($addSites -match '^[SsYy]') {
        Write-Host "`nDigite os sites que deseja testar (pressione Enter vazio para finalizar):" -ForegroundColor Cyan
        Write-Host "Exemplos: exemplo.com, meusite.com.br, 8.8.8.8" -ForegroundColor Gray

        do {
            Write-Host "Site: " -NoNewline -ForegroundColor Yellow
            $site = Read-Host

            if (![string]::IsNullOrWhiteSpace($site)) {
                $validDomain = Test-ValidDomain -Domain $site.Trim()

                if ($validDomain) {
                    $userSites += $validDomain
                    Write-Host "Adicionado: $validDomain" -ForegroundColor Green
                }
                else {
                    Write-Host "Formato invalido: $site" -ForegroundColor Red
                }
            }
        } while (![string]::IsNullOrWhiteSpace($site))
    }

    return $userSites
}

# Une os sites padrão aos passados por parâmetro
$allWebsites = $defaultWebsites + $AdditionalSites

# Se não vieram sites extras no parâmetro, pede ao usuário
if ($AdditionalSites.Count -eq 0) {
    $userSites      = Get-AdditionalSites
    $allWebsites   += $userSites
}

# Limpa itens vazios e remove duplicatas
$allWebsites = $allWebsites |
    Where-Object { ![string]::IsNullOrWhiteSpace($_) } |
    Sort-Object -Unique

# Inicia contadores de sucesso/falha e prepara array para resultados detalhados
$successCount    = 0
$failCount       = 0
$detailedResults = @()

# Detecta versão do PowerShell para usar parâmetros corretos
$isPowerShell7 = $PSVersionTable.PSVersion.Major -ge 7

# Loop principal: testa cada site da lista
foreach ($site in $allWebsites) {
    try {
        Write-Host "Testando $site..." -NoNewline -ForegroundColor Gray
        
        # PowerShell 7+ usa -TimeoutSeconds, PowerShell 5.1 usa sintaxe diferente
        if ($isPowerShell7) {
            $response = Test-Connection `
                -ComputerName    $site `
                -Count           $PingCount `
                -TimeoutSeconds  $TimeoutSeconds `
                -ErrorAction     Stop
        }
        else {
            # Windows PowerShell 5.1 - usa -Count e timeout via WMI (sem parametro direto)
            $response = Test-Connection `
                -ComputerName    $site `
                -Count           $PingCount `
                -ErrorAction     Stop
        }

        if ($response) {
            # PowerShell 7 usa ResponseTime, PowerShell 5.1 usa ResponseTimeToLive ou calcular
            if ($isPowerShell7) {
                $avgTime = ($response | Measure-Object ResponseTime -Average).Average
            }
            else {
                # No PS 5.1, usamos a propriedade ResponseTime (em ms)
                $avgTime = ($response | Measure-Object -Property ResponseTime -Average).Average
            }
            
            Write-Host "`r[OK] $site - Tempo medio: $([math]::Round($avgTime, 2))ms" -ForegroundColor Green
            $successCount++

            $detailedResults += [PSCustomObject]@{
                Site          = $site
                Status        = "Sucesso"
                TempoResposta = "$([math]::Round($avgTime, 2))ms"
                Erro          = ""
            }
        }
    }
    catch [System.Net.NetworkInformation.PingException] {
        $failCount++
        $detailedResults += [PSCustomObject]@{
            Site          = $site
            Status        = "Falha"
            TempoResposta = "N/A"
            Erro          = "Timeout ou host inacessivel"
        }
        Write-Host "`r[FALHA] $site - Timeout ou host inacessivel" -ForegroundColor Red
    }
    catch {
        $failCount++
        $detailedResults += [PSCustomObject]@{
            Site          = $site
            Status        = "Falha"
            TempoResposta = "N/A"
            Erro          = $_.Exception.Message
        }
        Write-Host "`r[FALHA] $site - Erro: $($_.Exception.Message)" -ForegroundColor Red
    }
}

# Exibe estatísticas finais
Write-Host "`nESTATISTICAS" -ForegroundColor Magenta
Write-Host "Sites testados: $($allWebsites.Count)" -ForegroundColor Cyan
Write-Host "Sucessos: $successCount" -ForegroundColor Green
Write-Host "Falhas: $failCount" -ForegroundColor Red

$successRate = if ($allWebsites.Count -gt 0) {
    [math]::Round(($successCount / $allWebsites.Count) * 100, 2)
} else { 0 }

$rateColor = if ($successRate -ge 80) { "Green" } elseif ($successRate -ge 50) { "Yellow" } else { "Red" }
Write-Host "Taxa de sucesso: $successRate%" -ForegroundColor $rateColor

# Montagem de relatório de configuração de rede
$networkInfo = ""
try {
    $networkConfig = Get-NetIPConfiguration |
        Where-Object { $_.NetAdapter.Status -eq "Up" -and $_.IPv4Address.Count -gt 0 }

    if ($networkConfig) {
        Write-Host "`nCONFIGURACAO DE REDE" -ForegroundColor Magenta
        foreach ($config in $networkConfig) {
            $networkInfo += "Interface: $($config.InterfaceAlias)`n"

            if ($config.IPv4Address) {
                $networkInfo += "IP: $($config.IPv4Address.IPAddress)`n"
            } else {
                $networkInfo += "IP: Nao configurado`n"
            }

            if ($config.IPv4DefaultGateway) {
                $networkInfo += "Gateway: $($config.IPv4DefaultGateway.NextHop)`n"
            } else {
                $networkInfo += "Gateway: Nao configurado`n"
            }

            if ($config.DNSServer -and $config.DNSServer.ServerAddresses) {
                $networkInfo += "DNS: $($config.DNSServer.ServerAddresses -join ', ')`n"
            } else {
                $networkInfo += "DNS: Nao configurado`n"
            }

            $networkInfo += "Status: $($config.NetAdapter.LinkSpeed)`n"
            $networkInfo += "---`n"
            Write-Host "---"
        }
    }
    else {
        $networkInfo = "Nenhuma interface de rede ativa encontrada."
        Write-Host "Nenhuma interface de rede ativa encontrada." -ForegroundColor Yellow
    }
}
catch {
    $networkInfo = "Erro ao obter configuracoes de rede: $($_.Exception.Message)"
    Write-Host "Erro ao obter configuracoes de rede: $($_.Exception.Message)" -ForegroundColor Red
}

Write-Host "`nTeste concluido!" -ForegroundColor Green

# Pergunta se deve salvar relatório
Write-Host "`nDeseja salvar os resultados em um arquivo na area de trabalho? (S/N): " -NoNewline -ForegroundColor Yellow
$saveResults = Read-Host

if ($saveResults -match '^[SsYy]') {
    try {
        $desktopPath = [Environment]::GetFolderPath("Desktop")
        $timestamp   = Get-Date -Format "yyyyMMdd_HHmmss"
        $filename    = "Teste_Conectividade_$timestamp.txt"
        $fullPath    = Join-Path $desktopPath $filename

        $content = @"
===============================================
RELATORIO DE TESTE DE CONECTIVIDADE
===============================================
Data/Hora: $(Get-Date -Format "dd/MM/yyyy HH:mm:ss")
Computador: $env:COMPUTERNAME
Usuario: $env:USERNAME
PARAMETROS DO TESTE:
- Timeout: $TimeoutSeconds segundos
- Pings por site: $PingCount
SITES TESTADOS: $($allWebsites -join ', ')
===============================================
RESULTADOS DETALHADOS:
===============================================
"@

        foreach ($result in $detailedResults) {
            $content += "`nSite: $($result.Site)"
            $content += "`nStatus: $($result.Status)"
            $content += "`nTempo de Resposta: $($result.TempoResposta)"
            if ($result.Erro) { $content += "`nErro: $($result.Erro)" }
            $content += "`n---"
        }

        $content += @"

===============================================
ESTATISTICAS FINAIS:
- Sites testados: $($allWebsites.Count)
- Sucessos: $successCount
- Falhas: $failCount
- Taxa de sucesso: $successRate%
===============================================
CONFIGURACAO DE REDE:
$networkInfo
===============================================
Relatorio gerado pelo Script de Teste de Conectividade
===============================================
"@

        $content | Out-File -FilePath $fullPath -Encoding UTF8

        Write-Host "[OK] Relatorio salvo com sucesso!" -ForegroundColor Green
        Write-Host "Local: $fullPath" -ForegroundColor Cyan
        Write-Host "Nome do arquivo: $filename" -ForegroundColor Cyan

        Write-Host "`nDeseja abrir o relatorio agora? (S/N): " -NoNewline -ForegroundColor Yellow
        $openFile = Read-Host
        if ($openFile -match '^[SsYy]') {
            Start-Process notepad.exe -ArgumentList $fullPath
            Write-Host "[OK] Arquivo aberto no Bloco de Notas!" -ForegroundColor Green
        }
    }
    catch {
        $fallbackFile = "Teste_Conectividade_$timestamp.txt"
        $content | Out-File -FilePath $fallbackFile -Encoding UTF8
        Write-Host "Arquivo salvo na pasta atual: $fallbackFile" -ForegroundColor Yellow
    }
}