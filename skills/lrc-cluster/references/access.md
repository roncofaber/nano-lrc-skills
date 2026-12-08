# Reaching Lawrencium from a workstation

Sources: [Logging in](https://scienceit-docs.lbl.gov/hpc/accounts/loggingin/), [MFA](https://scienceit-docs.lbl.gov/hpc/accounts/mfa/), [Data transfer node](https://scienceit-docs.lbl.gov/hpc/data-transfer-node/), [Open OnDemand](https://scienceit-docs.lbl.gov/hpc/openondemand/overview/).

## SSH logins

- Hosts: `lrc-login.lbl.gov` (round-robin over the login nodes) for editing and submitting, `lrc-xfer.lbl.gov` for transfers. Both need MFA: the password is the PIN followed by the OTP, with no space.
- sshd closes the connection after a few failed methods ("Too many authentication failures"). An ssh-agent holding several keys uses them up before the OTP prompt, so give the host `IdentitiesOnly yes` and only the key it accepts.
- sshd refuses a second session on an authenticated connection (`mux_client_request_session: session request failed: Session open refused by peer`). `ControlMaster` gives no extra sessions: each new `ssh` falls back to a fresh login. Open more terminals in tmux on the login node instead.
- A login logs a line on the cluster: batch an agent's commands into one `ssh HOST '...'` call.

## SSH certificate (no OTP per login)

- Science IT's [lrc-scripts](https://github.com/lbnl-science-it/lrc-scripts) `request_cert.sh` trades the username, PIN and OTP for a signed certificate from `https://msm.scs.lbl.gov`, valid 12 hours by default (`-l LIFETIME`). `lrc-login.lbl.gov` and `lrc-xfer.lbl.gov` accept it with no prompt until it expires; `rocky8-login.lbl.gov` rejects it. Needs `python3`, `curl` and `ssh-keygen`.
- `request_cert.sh -p lrc` writes `~/.ssh/ssh_certs/lrc_cert`, `lrc_cert.pub` and `lrc_cert-cert.pub`, skips the request while the certificate is valid, and appends a `Host lrc-login` block to `~/.ssh/config` unless a line matching `Host.*lrc-login` exists. When `~/.ssh/config` is managed elsewhere (a dotfiles link), call it with `-o ~/.ssh/ssh_certs -n lrc_cert` instead, which skips both the validity check and the config edit, and add the block yourself:

  ```
  Host lrc-login
      HostName                 lrc-login.lbl.gov
      User                     USER
      IdentityFile             ~/.ssh/ssh_certs/lrc_cert
      CertificateFile          ~/.ssh/ssh_certs/lrc_cert-cert.pub
      IdentitiesOnly           yes
      PreferredAuthentications publickey,keyboard-interactive
  ```

- `ssh-keygen -L -f ~/.ssh/ssh_certs/lrc_cert-cert.pub` shows the `Valid:` window. After expiry the same block falls back to PIN+OTP.
- Agents cannot renew it: renewal needs the user's OTP. Check the window first and ask the user to renew.

## VS Code Remote-SSH

The certificate block above works for VS Code Remote-SSH on the login node; keep computation off it. For a compute node inside an allocation, add `Host n????.???` with `ProxyJump lrc-login`, `HostName %h` and the same `User`, then connect to the allocated node's name.

## Without SSH

- Open OnDemand, `https://lrc-ondemand.lbl.gov` (CILogon, choose Lawrence Berkeley National Laboratory): shell (Clusters > LRC Shell Access), file browser, Slurm job list, and Jupyter, VS Code, RStudio, Matlab and desktop sessions, which run as charged Slurm jobs.
- Globus (`https://globus.lbl.gov`, endpoint `lbnl#lrc`) is the recommended route for large transfers; `scp` and `rsync` go through `lrc-xfer.lbl.gov`.
