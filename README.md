# Duplication-only sample

Every file here is clean and safe. The *only* problem is deliberate copy-paste, so you can see
CodeGuard's duplication metrics on their own.

| Duplicated pair | Language |
|---|---|
| `python/orders.py` ⇄ `python/invoices.py` | Python (two functions) |
| `js/cartService.js` ⇄ `js/wishlistService.js` | JavaScript |
| `java/CustomerReport.java` ⇄ `java/SupplierReport.java` | Java |
| `dotnet/CustomerService.cs` ⇄ `dotnet/SupplierService.cs` | C# |
| `python/utils.py` | unique (control file) |

## Run it
1. Install jscpd on the runner: `sudo npm install -g jscpd`
2. Push to a new GitHub repo, add secrets `CG_URL` and `CG_API_TOKEN` (Settings → Secrets and variables → Actions).
3. The workflow runs on a self-hosted runner. To try it by hand instead:
   ```bash
   export CG_URL=http://<VM-IP>:8080 CG_API_TOKEN=<token> CG_PROJECT=dup-sample
   bash scripts/codeguard-scan.sh
   ```
4. Open CodeGuard → `dup-sample` → "Code duplication" card.

To see the gate react, set `CG_GATE_DUP_PCT: "15"` on the CodeGuard server: the scan then fails if more than 15% of lines are duplicated.
