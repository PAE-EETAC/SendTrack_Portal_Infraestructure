FROM odoo:19.0

# El contexto de build es el repositorio SendTrack-Odoo-Addons.
USER root
COPY requirements.txt /tmp/requirements.txt
RUN pip install --no-cache-dir --break-system-packages -r /tmp/requirements.txt
COPY --chown=odoo:odoo sendtrack_api /mnt/extra-addons/sendtrack_api
COPY --chown=odoo:odoo logistics_companies /mnt/extra-addons/logistics_companies
USER odoo
