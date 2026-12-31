# Lab Hyper-V cluster: two hosts, a file share witness, and the VMs that must keep running if a host fails
@{
    Name          = 'LAB-HVC01'
    StaticAddress = '10.0.10.50'
    Nodes         = @('HV01', 'HV02')
    Witness       = '\\fs01.lab.local\ClusterWitness$'
    VMs           = @('APP01', 'FS02', 'WSUS01')
}