{ config, ... }:
{
  my.zfs = {
    # The first 8 hex characters of /etc/machine-id, which the reinstall
    # keeps, so the pools' recorded host ID stays saradomin's.
    hostId = "c9f0eb3c";
    # 3 GiB of the 16 GiB; the k3s pods need most of the rest.
    arcMax = 3 * 1024 * 1024 * 1024;
    # The pool on the 4 TB USB disk. Saradomin boots without it.
    extraPools = [ "media" ];
  };

  # Every volume lives in an OpenEBS ZFS class, on rpool/k8s or the media
  # pool, so the local-path provisioner has nothing left to serve.
  my.k3s.disable = [ "local-storage" ];

  # The ARC, and 1.5 GiB for the k3s process. The rest of the system takes
  # about 1 GiB more, but reserving it too would leave the pods less than they
  # request: 10.3 GiB in December 2026, against the 10.9 GiB this leaves.
  my.k3s.systemReservedMemory = config.my.zfs.arcMax + 1536 * 1024 * 1024;
}
