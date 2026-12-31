for spec in (backup_complete --fish)
    set -l fields (string split '|' -- "$spec")
    switch $fields[2]
        case CHOICE
            complete -c backup -l $fields[1] -x -a "$fields[4]" -d "$fields[3]"
        case VARIABLE_NAME
            complete -c backup -l $fields[1] -x -a '(set -n)' -d "$fields[3]"
        case FILE_NAME
            complete -c backup -l $fields[1] -r -F
        case FLAG
            complete -c backup -l $fields[1]
    end
end
