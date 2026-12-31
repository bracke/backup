Register-ArgumentCompleter -Native -CommandName backup -ScriptBlock {
    param($wordToComplete, $commandAst, $cursorPosition)
    $prior = @($commandAst.CommandElements | Where-Object {
        $_.Extent.EndOffset -le ($cursorPosition - $wordToComplete.Length)
    })
    $previous = if ($prior.Count) { $prior[-1].Extent.Text } else { '' }
    backup_complete --powershell "@$wordToComplete" "@$previous"
}
