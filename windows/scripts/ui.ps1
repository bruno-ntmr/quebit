# UI Automation helper for checking QueBit in the VM without a mouse.
#   ui.ps1 select <row index>        select a torrent row (0-based, as shown)
#   ui.ps1 tab <name|index>          select a tab by its header or 0-based index
#   ui.ps1 click <name>              invoke a button / menu item by its visible name
#   ui.ps1 dump                      list named controls of the QueBit window
param([string]$cmd, [string]$arg)
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$root = [System.Windows.Automation.AutomationElement]::RootElement
$cond = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ProcessIdProperty,
    (Get-Process QueBit | Select-Object -First 1).Id)
$wins = $root.FindAll([System.Windows.Automation.TreeScope]::Children, $cond)
$win = $wins | Where-Object { $_.Current.ControlType -eq [System.Windows.Automation.ControlType]::Window } | Select-Object -First 1
function All($type) {
  $c = New-Object System.Windows.Automation.PropertyCondition([System.Windows.Automation.AutomationElement]::ControlTypeProperty, $type)
  $win.FindAll([System.Windows.Automation.TreeScope]::Descendants, $c)
}
switch ($cmd) {
  'select' {
    $rows = All ([System.Windows.Automation.ControlType]::DataItem)
    $rows[[int]$arg].GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
  }
  'tab' {
    $tabs = All ([System.Windows.Automation.ControlType]::TabItem)
    $t = if ($arg -match '^\d+$') { $tabs[[int]$arg] } else { $tabs | Where-Object { $_.Current.Name -eq $arg } | Select-Object -First 1 }
    $t.GetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern).Select()
  }
  'click' {
    $all = $win.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
    $b = $all | Where-Object { $_.Current.Name -eq $arg -or $_.Current.AutomationId -eq $arg } | Select-Object -First 1
    $b.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
  }
  'dump' {
    $all = $win.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)
    $all | Where-Object { $_.Current.Name } | Select-Object -First 80 | ForEach-Object { "$($_.Current.ControlType.ProgrammaticName) | $($_.Current.Name)" }
  }
}
