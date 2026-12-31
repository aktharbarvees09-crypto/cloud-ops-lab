# Lab update rings. IT servers are the Pilot ring: they install approved updates every night,
# so problems show up there first. Finance and HR are Production: they install on Saturdays.
# InstallDay: 0 = every day, 1 = Sunday ... 7 = Saturday. InstallHour: 0-23, server local time.
@{
    Languages = @('en')
    Rings     = @(
        @{ Name = 'Pilot'; OUs = @('IT'); InstallDay = 0; InstallHour = 3 }
        @{ Name = 'Production'; OUs = @('Finance', 'HR'); InstallDay = 7; InstallHour = 3 }
    )
}