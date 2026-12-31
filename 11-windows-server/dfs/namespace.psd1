# Lab DFS namespace: one folder per department, each pointing at that department's own share
@{
    Name      = 'Lab'
    ShareRoot = 'C:\Shares'
    Folders   = @(
        @{ Name = 'IT'; Group = 'GG-IT' }
        @{ Name = 'Finance'; Group = 'GG-Finance' }
        @{ Name = 'HR'; Group = 'GG-HR' }
    )
}